import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import '../../../shared/widgets/avatars/profile_avatar.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/profile_provider.dart';
import '../../../shared/widgets/avatars/initials_avatar.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/forms/custom_text_field.dart';
import '../../../shared/widgets/forms/custom_dropdown_field.dart';
import '../../../shared/widgets/dialogs/confirm_discard_dialog.dart';
import '../../../shared/widgets/dialogs/loading_dialog.dart';
import '../../../shared/widgets/forms/dialog_input_decoration.dart';
import '../../../shared/widgets/sheets/image_source_action_sheet.dart';
import '../../../shared/widgets/images/full_image_screen.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/haptics_service.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Screen showing the signed-in user's profile details, with an edit mode.
///
/// In edit mode the name, email, phone, mobile, website, job title, related
/// company, address and photo can be changed. Edits are written through
/// [ProfileProvider], which queues them when offline. The screen pops with `true`
/// when something was saved. Fields that don't exist on the connected Odoo version
/// (e.g. mobile on Odoo 19, company on Odoo 17) are hidden or read-only.
class ProfileDetailScreen extends StatefulWidget {
  const ProfileDetailScreen({super.key});

  @override
  State<ProfileDetailScreen> createState() => _ProfileDetailScreenState();
}

/// State for [ProfileDetailScreen]; owns the form controllers, edit mode and save flow.
class _ProfileDetailScreenState extends State<ProfileDetailScreen> {
  /// Whether the fields are currently editable.
  bool _isEditMode = false;
  /// True while a save is in progress, which disables the Save and Cancel actions.
  bool _isSaving = false;
  /// Whether the blocking loading dialog is currently shown, so it is opened and closed exactly once.
  bool _isShowingLoadingDialog = false;
  /// Whether any save succeeded; returned to the previous screen when this one is popped.
  bool _saveSuccess = false;
  /// Local preview of the photo just picked, shown until the provider holds the saved avatar.
  File? _pickedImageFile;
  /// Base64 data of the picked photo, waiting to be uploaded.
  String? _pickedImageBase64;
  /// Picker used to choose a new profile photo from the camera or gallery.
  final ImagePicker _picker = ImagePicker();

  // Removed local connectivity tracking; we rely on ProfileProvider.hasInternet

  /// Form key for validation
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  /// Text controllers for editable fields
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _mobileController = TextEditingController();
  final TextEditingController _websiteController = TextEditingController();
  final TextEditingController _functionController = TextEditingController();

  /// Related company state
  int? _relatedCompanyId;
  String? _relatedCompanyName;

  /// Responsive scaler: baseline iPhone 12 width (390)
  double _rs(BuildContext context, double size) {
    final w = MediaQuery.of(context).size.width;
    final scale = (w / 390.0).clamp(0.85, 1.2);
    return size * scale;
  }

  /// Fills the controllers from the provider and loads the related company after the first frame.
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateControllers();
      _loadRelatedCompany();
    });
  }

  /// Re-syncs the controllers with the provider's data, but only while not editing so typed text is never overwritten.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // This fires on ANY inherited-widget change this widget depends on —
    // not just when the profile data changes. Because build() reads
    // MediaQuery (via _rs()), moving focus from one field to another
    // (which shifts the keyboard's viewInsets) also triggers this. While
    // editing, blindly re-syncing every controller from provider.userData
    // here overwrote whatever the user had just typed in the field they
    // were leaving with the old server value — every "type in one field,
    // tap into the next" was silently reverting the previous field. Only
    // resync while the user isn't actively editing.
    if (mounted && !_isEditMode) {
      _updateControllers();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _mobileController.dispose();
    _websiteController.dispose();
    _functionController.dispose();
    super.dispose();
  }

  //Connectivity is managed by ProfileProvider.hasInternet

  /// Converts an Odoo field value to editable text; `null`, `false` and empty values become an empty string.
  String _normalizeForEdit(dynamic value) {
    if (value == null) return '';
    if (value is bool) return value ? 'true' : '';
    final s = value.toString().trim();
    if (s.isEmpty) return '';
    if (s.toLowerCase() == 'false') return '';
    return s;
  }

  /// Copies the provider's current profile values into the text controllers.
  void _updateControllers() {
    final provider = context.read<ProfileProvider>();
    final userData = provider.userData;
    if (userData != null) {
      _nameController.text = _normalizeForEdit(userData['name']);
      _emailController.text = _normalizeForEdit(userData['email']);
      _phoneController.text = _normalizeForEdit(userData['phone']);
      _mobileController.text = _normalizeForEdit(userData['mobile']);
      _websiteController.text = _normalizeForEdit(userData['website']);
      _functionController.text = _normalizeForEdit(userData['function']);
    }
  }

  /// Loads the partner's related company (`parent_id`) and stores its id and name for display.
  Future<void> _loadRelatedCompany() async {
    final provider = context.read<ProfileProvider>();
    final company = await provider.loadRelatedCompany();
    if (mounted && company != null) {
      setState(() {
        _relatedCompanyId = company['id'] as int?;
        _relatedCompanyName = company['name'] as String?;
      });
    }
  }

  /// Discards the edits by restoring the controllers from the provider and leaves edit mode.
  void _cancelEdit() {
    _updateControllers();
    setState(() => _isEditMode = false);
  }

  /// Picks a photo from [source], downscales it, uploads it via [_saveImage] and reports the outcome in a snackbar.
  Future<void> _pickImageFromSource(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 80,
        maxWidth: 600,
      );
      if (picked == null || !mounted) return;

      setState(() => _pickedImageFile = File(picked.path));
      final bytes = await picked.readAsBytes();
      if (!mounted) return;

      setState(() => _pickedImageBase64 = base64Encode(bytes));

      await _saveImage();
      if (mounted) {
        if (HapticsService.isSupported) {
          await HapticsService.success();
        }
        CustomSnackbar.showSuccess(context, 'Image updated successfully');
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(context, 'Failed to update image: $e');
      }
    }
  }

  /// Opens the camera/gallery chooser, which continues in [_pickImageFromSource].
  void _showImageSourceActionSheet() {
    showImageSourceActionSheet(context, onSourceSelected: _pickImageFromSource);
  }

  /// Uploads the picked photo through the provider behind a loading dialog and clears the local preview on success.
  Future<void> _saveImage() async {
    if (_pickedImageBase64 == null || !mounted) return;

    final navigator = Navigator.of(context);
    _showLoadingDialog(context, 'Saving Image');
    try {
      final provider = context.read<ProfileProvider>();
      await provider.updateProfileImage(_pickedImageBase64!);

      // Drop the raw local-file preview now that the provider holds the
      // sanitized avatar bytes, so the UI shows the same clean image the
      // rest of the app displays instead of the unsanitized picked file.
      if (mounted) setState(() => _pickedImageFile = null);
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(context, 'Failed to update image: $e');
      }
    } finally {
      if (!mounted) return;
      if (_isShowingLoadingDialog) {
        _isShowingLoadingDialog = false;
        if (navigator.canPop()) navigator.pop();
      }
    }
  }

  /// Validates the form and saves every changed field.
  ///
  /// Changes are split by target model: `res.users` (name, email, work phone,
  /// job title where supported) and `res.partner` (phone, mobile, website,
  /// function). On servers where `res.users.job_title` is not writable (Odoo 19) the
  /// job title is additionally written straight to the employee as a best effort.
  /// Shows a loading dialog while saving and a success or error snackbar after.
  Future<void> _saveAllChanges() async {
    if (!_formKey.currentState!.validate()) {
      CustomSnackbar.showError(
        context,
        'Please fix the validation errors before saving',
      );
      return;
    }

    setState(() => _isSaving = true);
    _showLoadingDialog(context, 'Saving Changes');

    bool isSuccess = false;
    Object? saveError;

    try {
      final provider = context.read<ProfileProvider>();
      final userData = provider.userData!;

      final userUpdates = <String, dynamic>{};
      final partnerUpdates = <String, dynamic>{};
      // Set only when job_title can't be written through `res.users`
      // (Odoo 19) and needs the narrow, best-effort direct-to-hr.employee
      // fallback instead -- see `ProfileProvider.canWriteEmployeeJobTitle`.
      String? jobTitleForEmployeeFallback;

      if (_nameController.text.trim() != _normalizeForEdit(userData['name'])) {
        userUpdates['name'] = _nameController.text.trim();
      }
      if (_emailController.text.trim() !=
          _normalizeForEdit(userData['email'])) {
        userUpdates['email'] = _emailController.text.trim();
      }
      if (_phoneController.text.trim() !=
          _normalizeForEdit(userData['phone'])) {
        final newPhone = _phoneController.text.trim();
        partnerUpdates['phone'] = newPhone;
        // On HR-enabled servers, "Phone" also displays hr.employee.work_phone
        // (via the related res.users.work_phone field, which stays
        // writable there on every supported version). Writing only the
        // Contact's phone leaves that separate field -- and therefore the
        // Employees app card -- unchanged, so mirror the edit there too.
        if (provider.hasWorkPhoneField) {
          userUpdates['work_phone'] = newPhone;
        }
      }

      // Skip entirely on servers with no mobile field (Odoo 19) — the
      // input isn't even shown there, and including the key would only
      // risk it reaching a write payload.
      if (!provider.serverHasNoMobileField &&
          _mobileController.text.trim() !=
              _normalizeForEdit(userData['mobile'])) {
        // Correct mapping: Work Mobile -> res.partner.mobile
        partnerUpdates['mobile'] = _mobileController.text.trim();
      }
      if (_websiteController.text.trim() !=
          _normalizeForEdit(userData['website'])) {
        partnerUpdates['website'] = _websiteController.text.trim();
      }
      if (_functionController.text.trim() !=
          _normalizeForEdit(userData['function'])) {
        final newFunction = _functionController.text.trim();
        partnerUpdates['function'] = newFunction;
        // Same reasoning as work_phone above: hr.employee.job_title is a
        // separate field from res.partner.function, and is what the
        // Employees app card actually shows.
        if (provider.hasJobTitleField) {
          if (provider.jobTitleWritableViaUsers) {
            // Normal path (17/18): res.users.job_title has a working
            // inverse, so it travels in the same write as name/email.
            userUpdates['job_title'] = newFunction;
          } else if (provider.canWriteEmployeeJobTitle) {
            // Odoo 19 fallback: res.users.job_title can't carry the
            // write there, so this is applied separately, straight to
            // hr.employee, best-effort (HR-officer accounts only).
            jobTitleForEmployeeFallback = newFunction;
          }
        }
      }

      if (userUpdates.isNotEmpty) {
        await provider.updateProfileFields(userUpdates);
      }
      if (partnerUpdates.isNotEmpty) {
        await provider.updatePartnerFields(partnerUpdates);
      }
      if (jobTitleForEmployeeFallback != null) {
        await provider.writeEmployeeJobTitleBestEffort(
          jobTitleForEmployeeFallback,
        );
      }

      isSuccess = true;
      _saveSuccess = true;
      setState(() => _isEditMode = false);
    } catch (e) {
      isSuccess = false;
      saveError = e;
    } finally {
      if (!mounted) return;

      // FIRST close loading dialog
      if (_isShowingLoadingDialog) {
        _isShowingLoadingDialog = false;
        Navigator.of(context).pop();
      }

      // THEN show snackbar
      if (isSuccess) {
        if (HapticsService.isSupported) {
          await HapticsService.success();
        }
        CustomSnackbar.showSuccess(context, 'Profile updated successfully');
      } else {
        if (HapticsService.isSupported) {
          await HapticsService.error();
        }
        CustomSnackbar.showError(context, 'Failed to save changes: $saveError');
      }

      setState(() => _isSaving = false);
    }
  }

  /// Handles leaving the screen, asking for confirmation first when there are unsaved edits; pops with [_saveSuccess].
  Future<void> _handleBack() async {
    if (_isEditMode && _hasUnsavedChanges()) {
      final shouldPop = await _showUnsavedChangesDialog();
      if (shouldPop && mounted) {
        Navigator.of(context).pop(_saveSuccess);
      }
      return;
    }
    if (mounted) {
      Navigator.of(context).pop(_saveSuccess);
    }
  }

  /// Returns whether any editable field differs from the provider's data (the mobile field is ignored when the server has none).
  bool _hasUnsavedChanges() {
    final provider = context.read<ProfileProvider>();
    final userData = provider.userData;
    if (userData == null) return false;

    return _nameController.text.trim() != _normalizeForEdit(userData['name']) ||
        _emailController.text.trim() != _normalizeForEdit(userData['email']) ||
        _phoneController.text.trim() != _normalizeForEdit(userData['phone']) ||
        // Ignored when the field doesn't exist server-side (Odoo 19), so a
        // hidden input can't raise a phantom "discard changes?" prompt.
        (!provider.serverHasNoMobileField &&
            _mobileController.text.trim() !=
                _normalizeForEdit(userData['mobile'])) ||
        _websiteController.text.trim() !=
            _normalizeForEdit(userData['website']) ||
        _functionController.text.trim() !=
            _normalizeForEdit(userData['function']);
  }

  /// Asks whether to discard unsaved changes; returns true when the user chooses to discard.
  Future<bool> _showUnsavedChangesDialog() async {
    final result = await ConfirmDiscardDialog.show(
      context,
      title: 'Discard Changes?',
      message:
          'You have unsaved changes that will be lost if you leave this page. Are you sure you want to discard these changes?',
      discardLabel: 'Discard',
      cancelLabel: 'Keep Editing',
    );
    return result ?? false;
  }

  /// Shows the blocking loading dialog with [message], unless one is already showing.
  void _showLoadingDialog(BuildContext context, String message) {
    if (_isShowingLoadingDialog || !mounted) return;
    _isShowingLoadingDialog = true;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    LoadingDialog.show(
      context,
      message: message,
      subtitle: 'Please wait while we process your request',
      barrierColor: Colors.black54,
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      cardColor: isDark ? const Color(0xFF212121) : Colors.white,
      messageStyle: Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: isDark ? Colors.white : Colors.grey[900],
      ),
      subtitleStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: isDark ? Colors.grey[400] : Colors.grey[600],
      ),
      indicator: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.12)
              : const Color(0xFF1E88E5).withOpacity(0.1),
          shape: BoxShape.circle,
        ),
        child: LoadingAnimationWidget.staggeredDotsWave(
          color: isDark ? Colors.white : const Color(0xFF1E88E5),
          size: 32,
        ),
      ),
    );
  }

  /// Opens a dialog to edit the street, city, ZIP, country and state.
  ///
  /// The states for an already selected country are loaded before the dialog is
  /// shown. On save the address is written through the provider behind a loading
  /// dialog.
  void _showEditAddressDialog() {
    final provider = context.read<ProfileProvider>();
    final userData = provider.userData;
    if (userData == null) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);

    final streetController = TextEditingController(
      text: _normalizeForEdit(userData['street']),
    );
    final street2Controller = TextEditingController(
      text: _normalizeForEdit(userData['street2']),
    );
    final cityController = TextEditingController(
      text: _normalizeForEdit(userData['city']),
    );
    final zipController = TextEditingController(
      text: _normalizeForEdit(userData['zip']),
    );

    int? selectedCountryId =
        userData['country_id'] is List &&
            userData['country_id'].isNotEmpty &&
            userData['country_id'][0] != null
        ? userData['country_id'][0] as int
        : null;
    int? selectedStateId =
        userData['state_id'] is List &&
            userData['state_id'].isNotEmpty &&
            userData['state_id'][0] != null
        ? userData['state_id'][0] as int
        : null;

    // Prime the states list for an address that already has a country set,
    // so its State dropdown isn't empty the moment the dialog opens.
    //
    // This used to live inside StatefulBuilder's own builder below, run on
    // every build. loadStates() sets a loading flag and calls
    // notifyListeners() as its very first statement, and ProfileProvider is
    // an ancestor of this dialog (via context.read above) that was
    // mid-rebuild at that exact moment -- triggering "setState() or
    // markNeedsBuild() called during build", which corrupted the widget
    // tree badly enough to cascade into everything downstream (disposed
    // TextEditingControllers, duplicate GlobalKeys, a snackbar looked up on
    // a deactivated widget). Calling it once here, before the dialog is
    // even shown -- not from inside anyone's build -- avoids all of that.
    if (selectedCountryId != null &&
        provider.states.isEmpty &&
        !provider.isLoadingStates) {
      provider.loadStates(selectedCountryId);
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: isDark ? Colors.grey[850] : Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Text(
              'Edit Address',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontWeight: FontWeight.w600,
              ),
            ),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CustomTextField(
                      controller: streetController,
                      labelText: 'Street Address',
                      hintText: 'Enter street address',
                      isDark: isDark,
                      isRequired: true,
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'This field is required'
                          : null,
                    ),
                    const SizedBox(height: 16),
                    CustomTextField(
                      controller: street2Controller,
                      labelText: 'Street Address 2',
                      hintText: 'Apartment, suite, etc. (optional)',
                      isDark: isDark,
                    ),
                    const SizedBox(height: 16),
                    CustomTextField(
                      controller: cityController,
                      labelText: 'City',
                      hintText: 'Enter city',
                      isDark: isDark,
                    ),
                    const SizedBox(height: 16),
                    CustomTextField(
                      controller: zipController,
                      labelText: 'ZIP Code',
                      hintText: 'Enter ZIP code',
                      isDark: isDark,
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 16),
                    _buildCountryDropdown(
                      selectedCountryId: selectedCountryId,
                      countries: provider.countries,
                      isLoading: provider.isLoadingCountries,
                      isDark: isDark,
                      theme: theme,
                      onChanged: (countryId) {
                        setDialogState(() {
                          selectedCountryId = countryId;
                          selectedStateId = null;
                        });
                        if (countryId != null) {
                          provider.loadStates(countryId);
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    _buildStateDropdown(
                      selectedStateId: selectedStateId,
                      states: provider.states,
                      isLoading: provider.isLoadingStates,
                      isDark: isDark,
                      theme: theme,
                      enabled: selectedCountryId != null,
                      onChanged: (stateId) {
                        setDialogState(() => selectedStateId = stateId);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  // Not disposed here: the dialog's own closing
                  // (fade/scale) transition keeps animating this route's
                  // TextFormFields, and therefore their controllers, for a
                  // few more frames after pop() returns -- disposing
                  // synchronously raced that animation and intermittently
                  // threw "A TextEditingController was used after being
                  // disposed" while it closed. These are plain local
                  // controllers with no State.dispose() of their own to
                  // hook into, so leaving them to the garbage collector
                  // once the dialog is gone is the standard, safe
                  // trade-off for a controller this short-lived and
                  // infrequently created.
                },
                style: TextButton.styleFrom(
                  foregroundColor: isDark ? Colors.grey[400] : Colors.grey[700],
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (streetController.text.trim().isEmpty) {
                    CustomSnackbar.showError(
                      context,
                      'Street address is required',
                    );
                    return;
                  }
                  final addressData = {
                    'street': streetController.text.trim(),
                    'street2': street2Controller.text.trim().isEmpty
                        ? false
                        : street2Controller.text.trim(),
                    'city': cityController.text.trim().isEmpty
                        ? false
                        : cityController.text.trim(),
                    'zip': zipController.text.trim().isEmpty
                        ? false
                        : zipController.text.trim(),
                    'country_id': selectedCountryId ?? false,
                    'state_id': selectedStateId ?? false,
                  };

                  final navigator = Navigator.of(context);
                  navigator.pop();

                  // See the Cancel button above: not disposed here for the
                  // same reason -- the closing dialog's own transition
                  // still needs these controllers alive for a few more
                  // frames.

                  _showLoadingDialog(context, 'Updating Address');
                  try {
                    await provider.updateAddressFields(addressData);
                    if (mounted) {
                      _isShowingLoadingDialog = false;
                      navigator.pop();
                      CustomSnackbar.showSuccess(
                        context,
                        'Address updated successfully',
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      _isShowingLoadingDialog = false;
                      navigator.pop();
                      CustomSnackbar.showError(
                        context,
                        'Failed to update address: $e',
                      );
                    }
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.primaryColor,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Save',
                  style: TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Builds the country dropdown for the address dialog; [onChanged] receives the selected country id (or null).
  Widget _buildCountryDropdown({
    required int? selectedCountryId,
    required List<Map<String, dynamic>> countries,
    required bool isLoading,
    required bool isDark,
    required ThemeData theme,
    required Function(int?) onChanged,
  }) {
    final validCountryIds = countries.map((c) => c['id']).toSet();
    final safeSelectedCountryId =
        selectedCountryId != null && validCountryIds.contains(selectedCountryId)
        ? selectedCountryId
        : null;

    final stringItems = isLoading
        ? [
            const DropdownMenuItem<String>(
              value: null,
              child: Text('Loading...'),
            ),
          ]
        : [
            const DropdownMenuItem<String>(
              value: null,
              child: Text(
                'Select Country',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
            ...countries.map(
              (country) => DropdownMenuItem<String>(
                value: country['id'].toString(),
                child: Text(country['name']),
              ),
            ),
          ];

    return CustomDropdownField(
      value: safeSelectedCountryId?.toString(),
      labelText: 'Country',
      hintText: 'Select Country',
      isDark: isDark,
      items: stringItems,
      onChanged: isLoading
          ? null
          : (value) => onChanged(value != null ? int.tryParse(value) : null),
      validator: (value) => value == null ? 'Please select a country' : null,
    );
  }

  /// Builds the state dropdown for the address dialog.
  ///
  /// It is disabled until a country is chosen; [onChanged] receives the selected
  /// state id (or null).
  Widget _buildStateDropdown({
    required int? selectedStateId,
    required List<Map<String, dynamic>> states,
    required bool isLoading,
    required bool isDark,
    required ThemeData theme,
    required bool enabled,
    required Function(int?) onChanged,
  }) {
    final validStateIds = states.map((s) => s['id']).toSet();
    final safeSelectedStateId =
        selectedStateId != null && validStateIds.contains(selectedStateId)
        ? selectedStateId
        : null;

    final stringItems = !enabled
        ? [
            const DropdownMenuItem<String>(
              value: null,
              child: Text(
                'Select country first',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
          ]
        : isLoading
        ? [
            const DropdownMenuItem<String>(
              value: null,
              child: Text('Loading...'),
            ),
          ]
        : [
            const DropdownMenuItem<String>(
              value: null,
              child: Text(
                'Select State/Province',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
            ...states.map(
              (state) => DropdownMenuItem<String>(
                value: state['id'].toString(),
                child: Text(state['name']),
              ),
            ),
          ];

    return CustomDropdownField(
      value: safeSelectedStateId?.toString(),
      labelText: 'State/Province',
      hintText: enabled
          ? (isLoading ? 'Loading...' : 'Select State/Province')
          : 'Select country first',
      isDark: isDark,
      items: stringItems,
      onChanged: (!enabled || isLoading)
          ? null
          : (value) => onChanged(value != null ? int.tryParse(value) : null),
    );
  }

  /// Opens a searchable dialog of company partners to choose the user's related company, then saves the selection.
  Future<void> _showRelatedCompanyPicker() async {
    final provider = context.read<ProfileProvider>();
    final userData = provider.userData;
    if (userData == null) return;

    final partnerId = userData['partner_id'];
    if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
      CustomSnackbar.showError(
        context,
        'Partner record not found for this user',
      );
      return;
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final TextEditingController searchCtrl = TextEditingController();
    List<Map<String, dynamic>> companies = [];
    bool loading = true;

    Future<void> loadCompanies([String q = '']) async {
      try {
        final domain = [
          ['is_company', '=', true],
        ];
        if (q.trim().isNotEmpty) {
          domain.add(['name', 'ilike', q.trim()]);
        }
        final res = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [domain],
          'kwargs': {
            'fields': ['id', 'name'],
            'limit': 20,
            'order': 'name asc',
          },
        });
        companies = (res as List).cast<Map<String, dynamic>>();
      } catch (e) {
        companies = [];
      } finally {
        loading = false;
      }
    }

    await loadCompanies();
    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlg) {
            return AlertDialog(
              backgroundColor: isDark ? Colors.grey[850] : Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              title: Text(
                'Select Related Company',
                style: TextStyle(color: isDark ? Colors.white : Colors.black87),
              ),
              content: SizedBox(
                width: 420,

                // The search field + the 320px list below it can exceed
                // the space left once the on-screen keyboard opens for
                // the search field itself -- AlertDialog doesn't shrink
                // or scroll its content on its own, so that used to
                // overflow ("RenderFlex overflowed... bottom") instead of
                // just scrolling out of view like the rest of the dialog
                // still fitting.
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: searchCtrl,
                        decoration: dialogInputDecoration(
                          isDark: isDark,
                          hintText: 'Search companies...',
                          prefixIcon: const Icon(Icons.search),
                        ),
                        onChanged: (val) async {
                          setDlg(() => loading = true);
                          await loadCompanies(val);
                          if (ctx.mounted) setDlg(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 320,
                        width: double.infinity,
                        child: loading
                            ? Center(
                                child: MoboLoader(color: theme.primaryColor),
                              )
                            : companies.isEmpty
                            ? Center(
                                child: Text(
                                  'No companies found',
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.grey[400]
                                        : Colors.grey[600],
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: companies.length,
                                separatorBuilder: (_, __) => Divider(
                                  height: .01,
                                  thickness: .01,
                                  color: isDark
                                      ? Colors.grey[800]
                                      : Colors.grey[200],
                                ),
                                itemBuilder: (ctx, i) {
                                  final c = companies[i];
                                  final selected = c['id'] == _relatedCompanyId;
                                  return ListTile(
                                    dense: true,
                                    title: Text(c['name'] ?? ''),
                                    trailing: selected
                                        ? Icon(
                                            Icons.check,
                                            color: theme.primaryColor,
                                            size: 18,
                                          )
                                        : null,
                                    onTap: () async {
                                      Navigator.of(ctx).pop(c);
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            );
          },
        );
      },
    ).then((selected) async {
      if (selected is Map<String, dynamic>) {
        try {
          _showLoadingDialog(context, 'Updating Related Company');
          await provider.updateRelatedCompany(selected['id'] as int?);
          if (!mounted) return;
          _isShowingLoadingDialog = false;
          Navigator.of(context).pop();
          setState(() {
            _relatedCompanyId = selected['id'] as int?;
            _relatedCompanyName = selected['name']?.toString();
          });
          CustomSnackbar.showSuccess(context, 'Related Company updated');
        } catch (e) {
          if (mounted) {
            _isShowingLoadingDialog = false;
            Navigator.of(context).pop();
            CustomSnackbar.showError(
              context,
              'Failed to update related company: $e',
            );
          }
        }
      }
    });
  }

  /// Builds one labelled profile field.
  ///
  /// Shows an editable input in edit mode (when a [controller] is given and the
  /// field is not [disabled]); otherwise a read-only row, optionally tappable via
  /// [onEdit] or explaining it cannot be modified when [showNonEditableMessage]
  /// is set.
  Widget _buildCustomTextField(
    BuildContext context,
    String labelText,
    String? value,
    List<List<dynamic>> icon, {
    VoidCallback? onEdit,
    bool disabled = false,
    TextEditingController? controller,
    TextInputType? keyboardType,
    bool showNonEditableMessage = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayValue =
        (value == null ||
            value.trim().isEmpty ||
            value.trim().toLowerCase() == 'false')
        ? 'Not set'
        : value;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          labelText,
          style: TextStyle(
            fontFamily: GoogleFonts.manrope(
              fontWeight: FontWeight.w400,
            ).fontFamily,
            color: isDark ? Colors.white70 : const Color(0xff7F7F7F),
          ),
        ),
        const SizedBox(height: 8),
        _isEditMode && controller != null && !disabled
            ? _buildEditableField(
                context,
                controller,
                keyboardType,
                labelText,
                isDark,
              )
            : _buildDisplayField(
                context,
                displayValue,
                icon,
                isDark,
                onEdit: onEdit,
                labelText: labelText,
                showNonEditableMessage: showNonEditableMessage,
              ),
      ],
    );
  }

  /// Builds the read-only row for a field, showing "Not set" in italics when the value is empty.
  Widget _buildDisplayField(
    BuildContext context,
    String displayValue,
    List<List<dynamic>> icon,
    bool isDark, {
    VoidCallback? onEdit,
    String? labelText,
    bool showNonEditableMessage = false,
  }) {
    return GestureDetector(
      onTap:
          onEdit ??
          (showNonEditableMessage && labelText != null
              ? () {
                  if (mounted) {
                    CustomSnackbar.showInfo(
                      context,
                      '$labelText cannot be modified from this screen',
                    );
                  }
                }
              : null),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: isDark ? AppColors.searchDark : const Color(0xffF8FAFB),
          border: Border.all(color: Colors.transparent, width: 1),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              HugeIcon(
                icon: icon,
                color: isDark ? Colors.white70 : Colors.black,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  displayValue,
                  style: TextStyle(
                    fontFamily: GoogleFonts.manrope(
                      fontWeight: FontWeight.w600,
                    ).fontFamily,
                    color: displayValue == 'Not set'
                        ? (isDark ? Colors.grey[500] : Colors.grey[500])
                        : (isDark ? Colors.white70 : const Color(0xff000000)),
                    fontStyle: displayValue == 'Not set'
                        ? FontStyle.italic
                        : FontStyle.normal,
                    fontSize: 14,
                    height: 1.2,
                    letterSpacing: 0.0,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds the text input row for a field, with a focus-coloured border and an inline validation message.
  Widget _buildEditableField(
    BuildContext context,
    TextEditingController controller,
    TextInputType? keyboardType,
    String labelText,
    bool isDark,
  ) {
    return Focus(
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: isDark
                      ? AppColors.searchDark
                      : const Color(0xffF8FAFB),
                  border: Border.all(
                    color: hasFocus
                        ? Theme.of(context).primaryColor
                        : Colors.transparent,
                    width: 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: _getIconForField(labelText),
                        color: isDark ? Colors.white70 : Colors.black,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: controller,
                          keyboardType: keyboardType,
                          validator: _getValidatorForField(labelText),
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          style: TextStyle(
                            fontFamily: GoogleFonts.manrope(
                              fontWeight: FontWeight.w600,
                            ).fontFamily,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xff000000),
                            fontSize: 14,
                            height: 1.2,
                            letterSpacing: 0.0,
                          ),
                          decoration: InputDecoration(
                            fillColor: Colors.transparent,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            errorBorder: InputBorder.none,
                            focusedErrorBorder: InputBorder.none,
                            hintText: controller.text.isEmpty
                                ? 'Enter $labelText'
                                : null,
                            hintStyle: TextStyle(
                              fontFamily: GoogleFonts.manrope(
                                fontWeight: FontWeight.w600,
                              ).fontFamily,
                              color: isDark
                                  ? Colors.grey[500]
                                  : Colors.grey[500],
                              fontStyle: FontStyle.italic,
                              fontSize: 14,
                              height: 1.2,
                              letterSpacing: 0.0,
                            ),
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                            errorStyle: const TextStyle(height: 0, fontSize: 0),
                          ),
                          cursorColor: isDark ? Colors.white70 : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_getValidatorForField(labelText) != null)
                _buildErrorMessage(controller, labelText, isDark),
            ],
          );
        },
      ),
    );
  }

  /// Returns the icon for the field named [labelText], defaulting to the user icon.
  List<List<dynamic>> _getIconForField(String labelText) {
    switch (labelText.toLowerCase()) {
      case 'full name':
        return HugeIcons.strokeRoundedUserAccount;
      case 'email':
        return HugeIcons.strokeRoundedMail01;
      case 'phone':
        return HugeIcons.strokeRoundedCall02;
      case 'mobile':
        return HugeIcons.strokeRoundedSmartPhone01;
      case 'website':
        return HugeIcons.strokeRoundedWebDesign02;
      case 'job title':
        return HugeIcons.strokeRoundedWorkHistory;
      default:
        return HugeIcons.strokeRoundedUserAccount;
    }
  }

  /// Returns the validator for the field named [labelText] (name required, email and website format), or null when it has none.
  String? Function(String?)? _getValidatorForField(String labelText) {
    switch (labelText.toLowerCase()) {
      case 'full name':
        return (value) {
          if (value == null || value.trim().isEmpty) {
            return 'Name is required';
          }
          return null;
        };
      case 'email':
        return (value) {
          if (value == null || value.trim().isEmpty) return null;
          final emailRegex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
          if (!emailRegex.hasMatch(value.trim())) {
            return 'Please enter a valid email address';
          }
          return null;
        };
      case 'website':
        return (value) {
          if (value == null || value.trim().isEmpty) return null;
          final urlRegex = RegExp(
            r'^(https?:\/\/)?(www\.)?[a-zA-Z0-9-]+(\.[a-zA-Z]{2,})+(\/.*)?$',
          );
          if (!urlRegex.hasMatch(value.trim())) {
            return 'Please enter a valid website URL';
          }
          return null;
        };
      default:
        return null;
    }
  }

  /// Builds the validation message shown under a field, updating live as the text in [controller] changes.
  Widget _buildErrorMessage(
    TextEditingController controller,
    String labelText,
    bool isDark,
  ) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        final validator = _getValidatorForField(labelText);
        final errorMessage = validator?.call(value.text);
        if (errorMessage == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 4, left: 4),
          child: Text(
            errorMessage,
            style: TextStyle(
              color: Colors.red[400],
              fontSize: 12,
              fontWeight: FontWeight.w400,
            ),
          ),
        );
      },
    );
  }

  /// Builds the avatar with its name below.
  ///
  /// Shows the just-picked photo if any, otherwise the saved avatar or initials.
  /// Tapping opens the full-size image; in edit mode a camera button lets the user
  /// change it.
  Widget _buildProfileImageSection(
    BuildContext context,
    bool isDark,
    bool isEditingDisabled,
    Uint8List? userAvatar,
    String? userName,
  ) {
    Widget photoWidget;
    if (_pickedImageFile != null) {
      photoWidget = ClipOval(
        child: Image.file(
          _pickedImageFile!,
          width: 120,
          height: 120,
          fit: BoxFit.cover,
        ),
      );
    } else {
      // Shimmer while the photo decodes or a new one is being saved; the
      // initials when there is none (or it can't be decoded).
      photoWidget = ProfileAvatar(
        bytes: userAvatar,
        name: userName,
        diameter: 120,
        isLoading: _isShowingLoadingDialog && userAvatar == null,
      );
    }

    return Center(
      child: Column(
        children: [
          GestureDetector(
            onTap: (!_isEditMode && userAvatar != null)
                ? () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => FullImageScreen(
                          title: 'Profile Photo',
                          imageBytes: userAvatar,
                        ),
                      ),
                    );
                  }
                : null,
            child: Stack(
              children: [
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isDark ? Colors.grey[600]! : Colors.grey[300]!,
                      width: 3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.1),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: photoWidget,
                ),
                if (_isEditMode && !isEditingDisabled)
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: InkWell(
                      onTap: _showImageSourceActionSheet,
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: Theme.of(context).primaryColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark ? Colors.grey[900]! : Colors.white,
                            width: 3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.2),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const HugeIcon(
                          icon: HugeIcons.strokeRoundedCamera02,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Consumer<ProfileProvider>(
            builder: (context, provider, child) {
              final userData = provider.userData;
              if (userData != null &&
                  _normalizeForEdit(userData['name']).isNotEmpty) {
                return Text(
                  _normalizeForEdit(userData['name']),
                  style: TextStyle(
                    fontSize: _rs(context, 15),
                    fontWeight: FontWeight.w400,
                    color: isDark ? Colors.grey[400] : Colors.grey[800],
                    letterSpacing: 0.1,
                  ),
                  textAlign: TextAlign.center,
                );
              }
              return const SizedBox.shrink();
            },
          ),
        ],
      ),
    );
  }

  /// Builds the screen: the app bar with Sync, Cancel and Edit/Save actions, an offline notice and the profile form.
  ///
  /// Back navigation is intercepted to confirm discarding unsaved changes.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Allow editing while offline; provider will queue updates for sync
    final bool isEditingDisabled = false;

    // Use class-level _rs(context, size) for responsive text

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (!didPop) {
          await _handleBack();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            'Profile Details',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black,
              fontSize: _rs(context, 18),
            ),
          ),
          leading: IconButton(
            onPressed: () async {
              await _handleBack();
            },
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedArrowLeft01,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
          actions: [
            // Pending sync action (visible when there are queued updates)
            Consumer<ProfileProvider>(
              builder: (context, provider, _) {
                if (!provider.hasPendingUpdates) return const SizedBox.shrink();
                final enabled = provider.hasInternet;
                return TextButton(
                  onPressed: enabled
                      ? () async {
                          await provider.processPendingUpdates();
                          if (!mounted) return;

                          // processPendingUpdates() only clears a pending
                          // entry once its write actually succeeds on the
                          // server (see ProfileProvider), so this
                          // correctly reflects whether the sync really
                          // went through instead of assuming success
                          // unconditionally.
                          if (provider.hasPendingUpdates) {
                            CustomSnackbar.showError(
                              context,
                              'Could not sync pending changes. Please try again.',
                            );
                          } else {
                            CustomSnackbar.showSuccess(
                              context,
                              'Synced pending changes',
                            );
                          }
                        }
                      : null,
                  child: Text(
                    'Sync',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                      color: enabled
                          ? (isDark
                                ? Colors.white
                                : Theme.of(context).primaryColor)
                          : (isDark ? Colors.white24 : Colors.black26),
                    ),
                  ),
                );
              },
            ),
            if (_isEditMode)
              Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: TextButton(
                  onPressed: _isSaving ? null : _cancelEdit,
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.2,
                      color: isDark ? Colors.grey[400] : Colors.grey[600],
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 0.0),
              child: TextButton(
                key: Key("button"),
                onPressed: isEditingDisabled || _isSaving
                    ? null
                    : () {
                        if (_isEditMode) {
                          _saveAllChanges();
                        } else {
                          setState(() {
                            _isEditMode = true;
                          });
                        }
                      },
                child: Text(
                  _isEditMode ? 'Save' : 'Edit',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                    color: _isEditMode
                        ? (isDark ? Colors.white : Colors.black)
                        : isDark
                        ? Colors.white
                        : Theme.of(context).primaryColor,
                  ),
                ),
              ),
            ),
          ],
          backgroundColor: isDark ? Colors.grey[900]! : Colors.white,
        ),
        backgroundColor: isDark ? Colors.grey[900]! : Colors.white,
        body: SafeArea(top: false, child: Consumer<ProfileProvider>(
          builder: (context, provider, child) {
            // Prefer cached data; avoid shimmer when offline
            if (provider.userData == null) {
              if (!provider.hasInternet) {
                // Offline: no shimmer, show friendly offline placeholder
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.wifi_off_rounded,
                          size: 40,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'You are offline. Profile will appear when data is available.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: _rs(context, 13)),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () =>
                              provider.fetchUserProfile(forceRefresh: true),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              if (provider.isLoading) {
                return ListShimmer.buildListShimmer(
                  context,
                  itemCount: 1,
                  type: ShimmerType.profile,
                );
              }
              return const Center(child: Text('No profile data available'));
            }

            final userData = provider.userData!;
            return RefreshIndicator(
              onRefresh: () => provider.fetchUserProfile(forceRefresh: true),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (!provider.hasInternet)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.searchDark
                                : const Color(0xFFFFF3CD),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFFFEEBA),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.wifi_off_rounded,
                                size: 18,
                                color: isDark
                                    ? Colors.white70
                                    : const Color(0xFF856404),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You are offline. Changes will be saved locally and auto-synced when you reconnect.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF856404),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildProfileImageSection(
                              context,
                              isDark,
                              isEditingDisabled,
                              provider.userAvatar,
                              provider.userData?['name']?.toString(),
                            ),
                            const SizedBox(height: 32),
                            const Text(
                              'Personal Information',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 20),
                            _buildCustomTextField(
                              context,
                              'Full Name',
                              userData['name']?.toString(),
                              HugeIcons.strokeRoundedUserAccount,
                              disabled: isEditingDisabled,
                              controller: _nameController,
                            ),
                            const SizedBox(height: 16),
                            _buildCustomTextField(
                              context,
                              'Email',
                              (userData['email'] ?? userData['email'])
                                  ?.toString(),
                              HugeIcons.strokeRoundedMail01,
                              disabled: isEditingDisabled,
                              controller: _emailController,
                              keyboardType: TextInputType.emailAddress,
                              showNonEditableMessage: false,
                            ),
                            const SizedBox(height: 16),
                            _buildCustomTextField(
                              context,
                              'Phone',
                              userData['phone']?.toString(),
                              HugeIcons.strokeRoundedCall02,
                              disabled: isEditingDisabled,
                              controller: _phoneController,
                              keyboardType: TextInputType.phone,
                            ),

                            // Odoo 19 dropped `mobile` from res.partner (17
                            // and 18 still have it). Showing an editable
                            // Mobile box on a server that has no such
                            // field just loses whatever the user types —
                            // it can't be written, so it reverts on the
                            // next refresh. Hide it instead, which is what
                            // Odoo 19's own form does.
                            if (!provider.serverHasNoMobileField) ...[
                              const SizedBox(height: 16),
                              _buildCustomTextField(
                                context,
                                'Mobile',
                                userData['mobile']?.toString(),
                                HugeIcons.strokeRoundedSmartPhone01,
                                disabled: isEditingDisabled,
                                controller: _mobileController,
                                keyboardType: TextInputType.phone,
                              ),
                            ],
                            const SizedBox(height: 16),
                            _buildCustomTextField(
                              context,
                              'Website',
                              userData['website']?.toString(),
                              HugeIcons.strokeRoundedWebDesign02,
                              disabled: isEditingDisabled,
                              controller: _websiteController,
                              keyboardType: TextInputType.url,
                            ),
                            const SizedBox(height: 16),
                            _buildCustomTextField(
                              context,
                              'Job Title',
                              userData['function']?.toString(),
                              HugeIcons.strokeRoundedWorkHistory,
                              disabled: isEditingDisabled,
                              controller: _functionController,
                            ),
                            // Odoo 17 hides this field entirely rather
                            // than showing it read-only.
                            if (!provider.isOdoo17) ...[
                              const SizedBox(height: 16),
                              _buildCustomTextField(
                                context,
                                'Company',
                                userData['company_id'] is List &&
                                        userData['company_id'].length > 1
                                    ? (userData['company_id'][1]?.toString() ??
                                          '')
                                    : '',
                                HugeIcons.strokeRoundedBuilding05,
                                disabled: isEditingDisabled,
                                showNonEditableMessage: true,
                              ),
                            ],
                            const SizedBox(height: 16),
                            _buildCustomTextField(
                              context,
                              'Related Company',
                              (_relatedCompanyName ?? ''),
                              HugeIcons.strokeRoundedBuilding01,
                              disabled: isEditingDisabled,
                              onEdit: _isEditMode && !isEditingDisabled
                                  ? _showRelatedCompanyPicker
                                  : null,
                              showNonEditableMessage: false,
                            ),
                            const SizedBox(height: 20),
                            _buildCustomTextField(
                              context,
                              'Address',
                              provider.formatAddress(userData),
                              HugeIcons.strokeRoundedLocation05,
                              onEdit: _isEditMode && !isEditingDisabled
                                  ? _showEditAddressDialog
                                  : null,
                              disabled: isEditingDisabled,
                            ),
                            const SizedBox(height: 32),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        )),
      ),
    );
  }
}
