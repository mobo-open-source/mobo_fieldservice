import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/session_service.dart';
import '../../login/services/odoo_server_database.dart';

/// State holder for the signed-in user's profile.
///
/// Loads the user from `res.users` (merged with their `res.partner` contact and,
/// when the HR module is installed, employee fields), caches it locally, and
/// writes edits back. Edits are queued and applied locally while offline and
/// replayed once connectivity returns. Differences between Odoo 17, 18 and 19
/// (mobile field, HR job title) are detected at runtime.
class ProfileProvider extends ChangeNotifier {
  /// True until the first profile load (or cached copy) is available.
  bool _isLoading = true;
  /// Latest profile record, merged from `res.users` and `res.partner`; null until loaded.
  Map<String, dynamic>? _userData;
  /// Decoded profile picture bytes, if the user has one.
  Uint8List? _userAvatar;
  /// Message of the last failed load or update, if any.
  String? _error;
  /// Last known connectivity state; when false, edits are queued instead of sent.
  bool _hasInternet = true;

  /// Whether the LAST `fetchUserProfile()` failure was actually a
  /// connectivity problem (per [_isConnectivityError]), as opposed to some
  /// other server-side error. The Configuration screen uses this to decide
  /// whether "Server Unreachable" is an honest description of what
  /// happened, instead of showing that label unconditionally any time
  /// [userData] is null (which also covers "still loading" and "a real,
  /// non-connectivity RPC error") -- see `ProfileScreen`'s error branch.
  bool _isConnectivityFailure = false;
  bool get isConnectivityFailure => _isConnectivityFailure;

  /// Bumped every time [resetState] runs (i.e. on every account switch/
  /// logout). [fetchUserProfile] captures the generation it started with
  /// and refuses to commit its result if that no longer matches by the
  /// time the RPC round-trip finishes -- see the comment at that check for
  /// why this is needed.
  int _sessionGeneration = 0;
  /// Countries loaded for the address pickers.
  List<Map<String, dynamic>> _countries = [];
  /// States of the currently selected country.
  List<Map<String, dynamic>> _states = [];
  /// Whether the country list is being loaded.
  bool _isLoadingCountries = false;
  /// Whether the state list is being loaded.
  bool _isLoadingStates = false;

  /// Subscription to connectivity changes; cancelled in [dispose].
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;


  /// Returns "Good Morning" (05:00-11:59), "Good Afternoon" (12:00-17:59) or "Good Evening" for the current local time.
  String getGreeting() {
    final currentTime = DateTime.now();
    final hour = currentTime.hour;

    if (hour >= 5 && hour < 12) {
      return 'Good Morning';
    } else if (hour >= 12 && hour < 18) {
      return 'Good Afternoon';
    } else {
      return 'Good Evening';
    }
  }

  /// SharedPreferences key for the cached profile JSON.
  static const String _cacheKeyUser = 'user_profile';
  /// SharedPreferences key meant for the profile's last write date; not currently used.
  static const String _cacheKeyUserWriteDate = 'user_profile_write_date';
  /// SharedPreferences key for queued offline `res.users` edits.
  static const String _cacheKeyPendingUserUpdates =
      'user_profile_pending_users';
  /// SharedPreferences key for queued offline `res.partner` edits.
  static const String _cacheKeyPendingPartnerUpdates =
      'user_profile_pending_partner';
  /// SharedPreferences key for the persisted result of the HR field probe.
  static const String _cacheKeyHrFields = 'user_profile_hr_fields';

  bool get isLoading => _isLoading;
  Map<String, dynamic>? get userData => _userData;
  Uint8List? get userAvatar => _userAvatar;
  String? get error => _error;
  bool get hasInternet => _hasInternet;
  List<Map<String, dynamic>> get countries => _countries;
  List<Map<String, dynamic>> get states => _states;
  bool get isLoadingCountries => _isLoadingCountries;
  bool get isLoadingStates => _isLoadingStates;

  /// Replaces the in-memory profile with [data] and notifies listeners (does not persist it).
  void setUserData(Map<String, dynamic> data) {
    _userData = data;
    notifyListeners();
  }

  /// Converts an Odoo field value to editable text.
  ///
  /// Odoo returns `false` for empty fields, so `null`, `false`, an empty string and
  /// the string "false" all become an empty string.
  String normalizeForEdit(dynamic value) {
    if (value == null) return '';
    if (value is bool) return value ? 'true' : '';
    final s = value.toString().trim();
    return (s.toLowerCase() == 'false' || s.isEmpty) ? '' : s;
  }

  /// Pending offline updates (merged per model)
  Map<String, dynamic> _pendingUserUpdates = {};
  Map<String, dynamic> _pendingPartnerUpdates = {};

  /// Normalize partner update keys to match server schema
  /// e.g., map legacy/mobile_phone to standard 'mobile'
  Map<String, dynamic> _normalizePartnerUpdates(Map<String, dynamic> updates) {
    final out = <String, dynamic>{};
    updates.forEach((key, value) {
      String k = key;
      if (k == 'mobile_phone') k = 'mobile';
      out[k] = value;
    });
    return out;
  }


  /// Which `res.partner` field holds the mobile number on THIS server, and
  /// whether that question has actually been answered yet.
  ///
  /// Odoo removed `mobile` from `res.partner` in 19 — 17 and 18 have both
  /// `phone` and `mobile`, while 19 keeps only `phone` (its `res.users`
  /// declares just `phone`, related to `partner_id.phone`). So the field
  /// genuinely doesn't exist on 19 and must be left out of every read and
  /// write, while still being used normally on 17/18.
  ///
  /// Three states, deliberately distinguished:
  ///   * `_mobileFieldResolved == false` → not probed yet (or the probe
  ///     failed and must be retried).
  ///   * resolved with a name → use that field.
  ///   * resolved with `null` → this server has no mobile field at all.
  ///
  /// The old code collapsed the last two into a single nullable string, so
  /// "no mobile field" was indistinguishable from "not checked", and a
  /// failed probe was cached as "absent" — which silently dropped the
  /// user's mobile edit from the write payload.
  bool _mobileFieldResolved = false;
  String? _mobileFieldName;

  /// True once the server has been probed and it really has no mobile field.
  bool get serverHasNoMobileField =>
      _mobileFieldResolved &&
      _mobileFieldName == null &&
      !_hasUserMobilePhoneField;

  /// Forgets the probe result so the next call re-detects.
  ///
  /// Essential on account switch: a cached `'mobile'` from an Odoo 17
  /// server would otherwise be sent to an Odoo 19 one, where the invalid
  /// field makes the whole write fail — taking the `phone` edit down with
  /// it, since both travel in the same payload.
  void resetMobileFieldDetection() {
    _mobileFieldResolved = false;
    _mobileFieldName = null;
  }

  /// Resolves the mobile field name, or throws when the server couldn't be
  /// asked (so callers can tell "absent" apart from "unknown" instead of
  /// quietly discarding data).
  ///
  /// Uses `fields_get`, NOT `ir.model.fields`: `base.group_user` (an
  /// ordinary field-service employee, not an ERP/Settings admin) has ZERO
  /// access to `ir.model.fields` on every supported Odoo release --
  /// confirmed against the actual `ir.model.access.csv` shipped with Odoo
  /// 17/18/19, which grants that model only to `group_erp_manager`. Probing
  /// it as a normal user always raised an AccessError here, so `mobile`
  /// resolution silently failed (and, since callers of this specific method
  /// deliberately don't swallow that failure, any save touching `mobile`
  /// failed loudly) for every non-admin account. `fields_get` reads the
  /// model's own field registry directly and requires no such right.
  Future<String?> _resolvePartnerMobileFieldName() async {
    if (_mobileFieldResolved) return _mobileFieldName;

    final fieldsInfo = await OdooSessionManager.callKwWithCompany({
      'model': 'res.partner',
      'method': 'fields_get',
      'args': [],
      'kwargs': {
        'allfields': ['mobile_phone', 'x_studio_mobile_phone', 'mobile'],
        'attributes': <String>[],
      },
    });

    final present = <String>{
      if (fieldsInfo is Map) for (final k in fieldsInfo.keys) k.toString(),
    };

    // Same precedence as before: a custom/Studio field wins over the
    // standard one when a database has both.
    _mobileFieldName = const ['mobile_phone', 'x_studio_mobile_phone', 'mobile']
        .cast<String?>()
        .firstWhere((f) => present.contains(f), orElse: () => null);
    _mobileFieldResolved = true;
    return _mobileFieldName;
  }

  /// Best-effort variant for the read path, where a failed probe should
  /// just mean "don't request the field this time" rather than an error.
  Future<String?> _getPartnerMobileFieldName() async {
    try {
      return await _resolvePartnerMobileFieldName();
    } catch (_) {
      return null;
    }
  }

  /// The connected server's major Odoo version (17, 18, 19, ...), resolved
  /// once per session from the already-cached session data (no extra RPC).
  /// Used to gate UI that should only differ on a specific version -- e.g.
  /// hiding the read-only "Company" field on Profile Details for Odoo 17
  /// (see `isOdoo17`).
  int? _serverMajorVersion;
  /// Whether the connected server runs Odoo 17.
  bool get isOdoo17 => _serverMajorVersion == 17;

  /// Resolves [_serverMajorVersion] from the session once; a failure leaves it unresolved so the next fetch retries.
  Future<void> _resolveServerVersion() async {
    if (_serverMajorVersion != null) return;
    try {
      _serverMajorVersion = await OdooSessionManager.getServerMajorVersion();
    } catch (_) {
      // Leave unresolved so the next fetch retries instead of permanently
      // treating the version as unknown.
    }
  }

  /// Whether the connected server has the HR module installed, which adds
  /// `job_title` / `work_phone` / the `private_*` address fields directly
  /// on `res.users` (related to `hr.employee`). Without HR, "Job Title" and
  /// "Phone" are only `res.partner.function` / `res.partner.phone` --
  /// generic Contacts fields with no employee record behind them.
  ///
  /// With HR installed, the Employees app shows `hr.employee.job_title` /
  /// `work_phone`, and its "Private Information" tab shows the `private_*`
  /// fields -- all entirely separate storage from `res.partner`. Writing
  /// only the partner fields leaves the Employees app card the user
  /// actually checks unchanged, which looks like the edit silently failed.
  ///
  /// Detected via `res.users.fields_get`, never `ir.model.fields` -- see
  /// `_resolvePartnerMobileFieldName` above for why that would silently
  /// fail (AccessError) for every non-admin account.
  bool _hrFieldsResolved = false;
  bool _hasJobTitleField = false;
  bool _hasWorkPhoneField = false;

  /// `res.users.mobile_phone` (HR's "Work Mobile"). Odoo 19+ removed the
  /// mobile field from `res.partner`, so with HR installed this is where the
  /// number lives; on 17/18 it is mirrored alongside `res.partner.mobile`.
  bool _hasUserMobilePhoneField = false;
  /// Whether `res.users` has an `employee_id` field on this server.
  bool _hasEmployeeIdField = false;
  /// Whether `res.users` exposes all of the employee's `private_*` address fields.
  bool _hasPrivateAddressFields = false;

  /// Whether `res.users.job_title` itself is writable. True on Odoo 17/18.
  /// False on Odoo 19: the `hr` module dropped `readonly=False` from that
  /// one related field there (every other HR-related field on `res.users`
  /// -- `work_phone`, the `private_*` ones -- kept it), so Odoo never
  /// generates a write-back (`inverse`) for it there; a write to it
  /// silently updates an in-memory cache value that's never persisted, no
  /// error, no effect. `fields_get`'s own `readonly` attribute reflects
  /// this directly (it's the same flag Odoo's own web client reads to grey
  /// out a field), so this is detected rather than guessed from a version
  /// number.
  bool _jobTitleWritableViaUsers = false;
  bool get jobTitleWritableViaUsers => _jobTitleWritableViaUsers;

  bool get hasJobTitleField => _hasJobTitleField;
  bool get hasWorkPhoneField => _hasWorkPhoneField;
  bool get hasPrivateAddressFields => _hasPrivateAddressFields;

  /// Whether the CURRENT account actually has an `hr.employee` linked --
  /// as opposed to `_hasEmployeeIdField`, which only means the *field*
  /// exists on this server's `res.users` model (HR installed).
  ///
  /// `employee_id` is a computed Many2one (`_compute_company_employee`):
  /// a technical/admin user with no employee record, or one whose employee
  /// is linked under a different company than the active one, reads back
  /// `False` here even though the schema fully supports the field.
  bool get _hasLinkedEmployee {
    final id = _userData?['employee_id'];
    return id is List && id.isNotEmpty && id[0] != null;
  }

  /// Whether a job_title edit should also be mirrored directly onto
  /// `hr.employee.job_title` -- the narrow fallback needed only when
  /// `res.users.job_title` itself can't carry the write (Odoo 19; see
  /// `jobTitleWritableViaUsers`).
  ///
  /// This fallback only succeeds for a user in HR's "Officer" group
  /// (`hr.group_hr_user`): confirmed against Odoo's own
  /// `hr/security/ir.model.access.csv`, a plain field-service employee has
  /// NO model-level access to `hr.employee` at all -- not even to their own
  /// record -- only `group_hr_user`/`group_system` get any rights there.
  /// (This is also why work_phone and the private address fields are never
  /// written to `hr.employee` directly, only through `res.users`: writing
  /// through the related field on `res.users` cascades via Odoo's
  /// related-field inverse, which updates the target record's cache
  /// directly and bypasses both that model-level ACL and any field-level
  /// `groups=` restriction -- the standard mechanism Odoo itself relies on
  /// for self-service edits of otherwise-restricted employee data.
  /// `res.users.job_title` has no such inverse on 19, so there is no
  /// ACL-safe path left for a plain employee there; a direct write is
  /// attempted as a best-effort bonus for privileged accounts only, and its
  /// failure for everyone else is swallowed rather than surfaced -- see
  /// `writeEmployeeJobTitleBestEffort`.)
  bool get canWriteEmployeeJobTitle =>
      _hasJobTitleField && !_jobTitleWritableViaUsers && _hasLinkedEmployee;

  /// Forgets the probe result so the next call re-detects. HR module
  /// presence is a per-server fact, so this must be re-probed on account
  /// switch just like the partner mobile field. Also drops the persisted
  /// copy (see `_cacheKeyHrFields`) so a stale result from the outgoing
  /// account's server can't be read back for the incoming one.
  void resetHrFieldDetection() {
    _hrFieldsResolved = false;
    _hasJobTitleField = false;
    _hasWorkPhoneField = false;
    _hasUserMobilePhoneField = false;
    _hasEmployeeIdField = false;
    _hasPrivateAddressFields = false;
    _jobTitleWritableViaUsers = false;
    unawaited(_clearHrFieldsCache());
  }

  /// Names of the employee private-address fields on `res.users`.
  static const List<String> _privateAddressFieldNames = [
    'private_street',
    'private_street2',
    'private_city',
    'private_zip',
    'private_state_id',
    'private_country_id',
  ];

  /// Returns the HR field probe results as a map suitable for persisting.
  Map<String, bool> _hrFieldsSnapshot() => {
        'hasJobTitleField': _hasJobTitleField,
        'hasWorkPhoneField': _hasWorkPhoneField,
    'hasUserMobilePhoneField': _hasUserMobilePhoneField,
        'hasEmployeeIdField': _hasEmployeeIdField,
        'hasPrivateAddressFields': _hasPrivateAddressFields,
        'jobTitleWritableViaUsers': _jobTitleWritableViaUsers,
      };

  /// Restores the HR field probe results from a map created by [_hrFieldsSnapshot].
  void _applyHrFieldsSnapshot(Map<String, dynamic> map) {
    _hasJobTitleField = map['hasJobTitleField'] == true;
    _hasWorkPhoneField = map['hasWorkPhoneField'] == true;
    _hasUserMobilePhoneField = map['hasUserMobilePhoneField'] == true;
    _hasEmployeeIdField = map['hasEmployeeIdField'] == true;
    _hasPrivateAddressFields = map['hasPrivateAddressFields'] == true;
    _jobTitleWritableViaUsers = map['jobTitleWritableViaUsers'] == true;
  }

  /// Loads a previously-persisted probe result for the active account.
  /// Returns whether one was found and applied.
  Future<bool> _loadHrFieldsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKeyHrFields);
      if (raw == null || raw.isEmpty) return false;
      _applyHrFieldsSnapshot(jsonDecode(raw) as Map<String, dynamic>);
      _hrFieldsResolved = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Persists the HR field probe results; failures are ignored.
  Future<void> _saveHrFieldsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKeyHrFields, jsonEncode(_hrFieldsSnapshot()));
    } catch (_) {
    }
  }

  /// Deletes the persisted HR field probe results; failures are ignored.
  Future<void> _clearHrFieldsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKeyHrFields);
    } catch (_) {
    }
  }

  /// Which `res.users` HR fields this server actually has, and which are
  /// actually writable there -- this differs across Odoo 17/18/19 (see
  /// `jobTitleWritableViaUsers`), so it's resolved once per account and
  /// persisted (see `_cacheKeyHrFields`) so the profile screen shows and
  /// writes the right fields immediately -- including on an offline cold
  /// start, before any network round-trip could otherwise answer this
  /// question.
  Future<void> _resolveHrFields() async {
    if (_hrFieldsResolved) return;

    if (await _loadHrFieldsCache()) {
      // Cached from an earlier session against this same account. Still
      // worth refreshing in case HR was installed/uninstalled since, but
      // that must not block callers on a network round-trip they don't
      // need -- the cached values already let the profile screen work
      // correctly, offline included.
      unawaited(_probeHrFields());
      return;
    }

    await _probeHrFields();
  }

  /// Asks the server (via `fields_get` on `res.users`) which HR fields exist and whether `job_title` is writable, then caches the result.
  ///
  /// On failure nothing is marked resolved, so the probe is retried on the next fetch.
  Future<void> _probeHrFields() async {
    try {
      // One `fields_get` call covers existence AND writability (via the
      // `readonly` attribute) in a single round-trip, and -- critically --
      // needs no `ir.model.access` grant on the model being introspected,
      // unlike `ir.model.fields`.
      final fieldsInfo = await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'fields_get',
        'args': [],
        'kwargs': {
          'allfields': [
            'job_title',
            'work_phone',
            'mobile_phone',
            'employee_id',
            ..._privateAddressFieldNames,
          ],
          'attributes': ['readonly'],
        },
      });

      final info = <String, dynamic>{
        if (fieldsInfo is Map)
          for (final entry in fieldsInfo.entries) entry.key.toString(): entry.value,
      };

      bool isReadonly(String name) {
        final desc = info[name];
        return desc is Map && desc['readonly'] == true;
      }

      _hasJobTitleField = info.containsKey('job_title');
      _hasWorkPhoneField = info.containsKey('work_phone');
      _hasUserMobilePhoneField = info.containsKey('mobile_phone');
      _hasEmployeeIdField = info.containsKey('employee_id');
      _jobTitleWritableViaUsers = _hasJobTitleField && !isReadonly('job_title');
      _hasPrivateAddressFields =
          _privateAddressFieldNames.every(info.containsKey);
      _hrFieldsResolved = true;
      await _saveHrFieldsCache();
    } catch (_) {
      // Leave unresolved so the next fetch retries the probe instead of
      // permanently assuming HR isn't installed.
    }
  }

  /// Adapts partner [normalized] updates to the connected server's schema.
  ///
  /// The internal `mobile` key is renamed to the field the server actually has,
  /// or dropped when the server has none (Odoo 19). Probe failures are not
  /// swallowed, so the write fails and gets queued instead of losing the value.
  Future<Map<String, dynamic>> _preparePartnerUpdatesForServer(
    Map<String, dynamic> normalized,
  ) async {
    // Map our internal 'mobile' to whichever field server supports
    if (!normalized.containsKey('mobile')) return normalized;

    // Deliberately NOT swallowing a probe failure here: if we can't tell
    // whether the field exists, the write must fail loudly and be queued
    // for retry rather than silently going out without the user's mobile
    // number.
    final fieldName = await _resolvePartnerMobileFieldName();

    if (fieldName == null) {
      // Confirmed absent (Odoo 19). Drop it rather than merging the number
      // into `phone`, and leave `phone` intact so its own edit still saves.
      final copy = Map<String, dynamic>.from(normalized);
      copy.remove('mobile');
      return copy;
    }
    if (fieldName == 'mobile') return normalized;
    final copy = Map<String, dynamic>.from(normalized);
    final value = copy.remove('mobile');
    copy[fieldName] = value;
    return copy;
  }

  /// Writes a `mobile` edit to `res.users.mobile_phone` (HR's Work Mobile) —
  /// the only home for it on Odoo 19+, and the Employees-app copy on 17/18.
  Future<void> _writeWorkMobile(Map<String, dynamic> normalized) async {
    if (!_hasUserMobilePhoneField || !normalized.containsKey('mobile')) return;
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return;
    await OdooSessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'write',
      'args': [
        [session.userId],
        {'mobile_phone': normalized['mobile']},
      ],
      'kwargs': {},
    });
  }

  /// Update multiple contact fields at once (on res.partner)
  Future<void> updatePartnerFields(Map<String, dynamic> updates) async {
    try {
      if (_userData == null) return;

      final partnerId = _userData!['partner_id'];
      if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
        throw Exception('Partner ID not found');
      }

      // Ensure keys are normalized before any processing
      final normalized = _normalizePartnerUpdates(updates);

      // Offline-first: if no internet, queue changes and apply locally
      if (!_hasInternet) {
        _mergeInto(_pendingPartnerUpdates, normalized);
        await _savePendingUpdates();
        await _applyLocalUserUpdates(normalized);
        return;
      }

      final toSend = await _preparePartnerUpdatesForServer(normalized);
      if (toSend.isNotEmpty) {
        await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'write',
          'args': [
            [partnerId[0]],
            toSend,
          ],
          'kwargs': {},
        });
      }
      await _writeWorkMobile(normalized);

      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
      if (!_isConnectivityError(e)) {
        // The server actively rejected this write -- surface it instead
        // of silently queuing it and pretending it succeeded.
        _error = 'Failed to update profile: $e';
        rethrow;
      }
      // Queue on connectivity failure and update local cache for smooth UX
      final normalized = _normalizePartnerUpdates(updates);
      _mergeInto(_pendingPartnerUpdates, normalized);
      await _savePendingUpdates();
      await _applyLocalUserUpdates(normalized);
    }
  }

  /// Starts connectivity tracking, loads the cached profile and pending edits, then fetches the profile and country list.
  Future<void> initialize() async {
    _startConnectivityListener();
    await loadCachedUser();
    await _loadPendingUpdates();
    await fetchUserProfile();
    await loadCountries();
  }

  /// Tracks connectivity changes and replays queued edits when the connection returns; also performs an initial check.
  void _startConnectivityListener() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((
      results,
    ) async {
      final hasNet = await _checkInternet();
      _hasInternet = hasNet;
      notifyListeners();
      if (hasNet) {
        await _processPendingUpdates();
      }
    });

    // Initial check
    _checkInternet().then((hasNet) {
      _hasInternet = hasNet;
      notifyListeners();
    });
  }

  /// Delegates to the app-wide [ConnectivityService] (timeout-bound, and
  /// what `OdooSessionManager`'s own RPC path actually relies on) instead
  /// of maintaining a separate, unbounded DNS lookup to an unrelated
  /// third-party host. That standalone check could report "no internet"
  /// (or simply hang) even while the real Odoo API was reachable and
  /// succeeding -- see `ProfileScreen`'s error branch for how this value
  /// is used.
  Future<bool> _checkInternet() =>
      ConnectivityService.instance.hasInternetAccess();

  /// Loads the profile and avatar saved on disk so the screen can render immediately, even offline.
  Future<void> loadCachedUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKeyUser);
      if (cached != null && cached.isNotEmpty) {
        final data = jsonDecode(cached) as Map<String, dynamic>;
        _userData = data;
        final img = data['image_1920'];
        if (img != null && img is String && img.isNotEmpty && img != 'false') {
          try {
            _userAvatar = base64Decode(img);
          } catch (_) {}
        }
        _isLoading = false;
        notifyListeners();
      }
    } catch (e) {
    }
  }

  /// Reads a field's display value, treating `null`/`''`/the literal
  /// string `'false'` (Odoo's own RPC representation of an empty field) as
  /// "not set".
  String? _val(dynamic v) {
    if (v == null) return null;
    final s = v.toString();
    return (s.isEmpty || s == 'false') ? null : s;
  }

  /// Fetches the current user's profile from Odoo and caches it.
  ///
  /// Reads `res.users`, then merges contact fields from `res.partner` and, where
  /// available, the employee's job title, work phone, work mobile and private
  /// address. If reading the optional HR fields is denied, retries with core
  /// fields only. A loading state is shown only when nothing is cached yet. Results
  /// of a call that was superseded by an account switch are discarded.
  Future<void> fetchUserProfile({bool forceRefresh = false}) async {
    // Captured now so this call can tell, once its RPCs finally resolve,
    // whether it's still fetching for the account that's actually active.
    final myGeneration = _sessionGeneration;

    // Only show loading state if we have no cached data
    // This allows silent background refresh when data exists
    if (_userData == null) {
      _isLoading = true;
    }
    _error = null;
    _isConnectivityFailure = false;
    notifyListeners();

    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null || session.userId == null) {
        if (myGeneration == _sessionGeneration) {
          _isLoading = false;
          notifyListeners();
        }
        return;
      }


      // Detect HR's res.users.job_title/work_phone/private_* before the
      // read so they can be requested by name -- an unconditional read
      // would throw an invalid-field error on installs without the HR
      // module.
      await _resolveHrFields();
      await _resolveServerVersion();

      // Read basic user fields from res.users (exclude unsupported fields like 'mobile')
      const coreFields = [
        'name',
        'login',
        'email',
        // phone/mobile live on res.partner; we will fetch them from partner below
        'website',
        'function',
        'image_1920',
        'company_id',
        'partner_id',
      ];

      dynamic res;
      try {
        res = await OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'read',
          'args': [
            [session.userId],
            [
              ...coreFields,
              if (_hasJobTitleField) 'job_title',
              if (_hasWorkPhoneField) 'work_phone',
              if (_hasUserMobilePhoneField) 'mobile_phone',
              if (_hasEmployeeIdField) 'employee_id',
              if (_hasPrivateAddressFields) ..._privateAddressFieldNames,
            ],
          ],
          'kwargs': {},
        });
      } catch (e) {
        // `fields_get` (in `_probeHrFields`) only confirms these fields
        // EXIST on `res.users` -- it says nothing about whether THIS
        // user can actually read their values. `job_title`/`work_phone`/
        // `private_*` are related fields backed by `hr.employee`, and
        // reading a related field still enforces the TARGET model's own
        // field-level ACL (unlike writing through it, which cascades via
        // the inverse and bypasses that ACL by design -- see
        // `canWriteEmployeeJobTitle`'s comment). So a plain employee
        // without HR Officer rights can hit an AccessError here even
        // though every flag below correctly says the field is present.
        // Retry once with just the guaranteed-safe core fields instead
        // of failing the whole profile over one field this account
        // can't see, and remember not to request the optional ones again
        // for this account (both in memory and on disk) so this doesn't
        // cost a failed round-trip on every future fetch.
        if (_hasJobTitleField ||
            _hasWorkPhoneField ||
            _hasEmployeeIdField ||
            _hasPrivateAddressFields) {
          _hasJobTitleField = false;
          _hasWorkPhoneField = false;
          _hasUserMobilePhoneField = false;
          _hasEmployeeIdField = false;
          _hasPrivateAddressFields = false;
          _jobTitleWritableViaUsers = false;
          await _saveHrFieldsCache();

          res = await OdooSessionManager.callKwWithCompany({
            'model': 'res.users',
            'method': 'read',
            'args': [
              [session.userId],
              coreFields,
            ],
            'kwargs': {},
          });
        } else {
          rethrow;
        }
      }

      if (res is List && res.isNotEmpty) {
        final data = res.first as Map<String, dynamic>;

        // Prefer the HR employee's job_title (what the Employees app
        // actually shows) over the generic Contacts function, but only
        // when it has a real value -- otherwise keep the Contacts value
        // so a never-set employee field doesn't blank out an existing
        // Contact value.
        final jobTitle = _val(data['job_title']);
        if (jobTitle != null) data['function'] = jobTitle;

        // If partner is linked, fetch phone/mobile from res.partner and merge for UI compatibility
        final partner = data['partner_id'];
        if (partner != null && partner is List && partner.isNotEmpty) {
          try {
            // Determine which mobile field exists to avoid invalid field errors
            final mobileFieldName = await _getPartnerMobileFieldName();
            final fields = <String>[
              'phone',
              'street',
              'street2',
              'city',
              'zip',
              'state_id',
              'country_id',
            ];
            if (mobileFieldName != null) fields.add(mobileFieldName);

            final partnerRes = await OdooSessionManager.callKwWithCompany({
              'model': 'res.partner',
              'method': 'read',
              'args': [
                [partner[0]],
                fields,
              ],
              'kwargs': {},
            });

            if (partnerRes is List && partnerRes.isNotEmpty) {
              final partnerData = partnerRes.first as Map<String, dynamic>;
              // Merge phone/mobile (and a few address fields if needed by UI)
              data['phone'] = partnerData['phone'];
              // Derive unified 'mobile' for UI using whichever field exists
              String? mobileValue;
              if (mobileFieldName != null) {
                final mv = partnerData[mobileFieldName];
                if (mv != null && mv.toString().isNotEmpty && mv != 'false') {
                  mobileValue = mv.toString();
                }
              }
              // If server has no mobile field, keep empty so UI treats it as separate and editable
              data['mobile'] = mobileValue ?? '';
              data['street'] = partnerData['street'];
              data['street2'] = partnerData['street2'];
              data['city'] = partnerData['city'];
              data['zip'] = partnerData['zip'];
              data['state_id'] = partnerData['state_id'];
              data['country_id'] = partnerData['country_id'];
            }
          } catch (e) {
          }
        }

        final workPhone = _val(data['work_phone']);
        if (workPhone != null) data['phone'] = workPhone;

        // The Employee's Work Mobile wins where it has a value, and is the
        // only source at all on servers whose `res.partner` has no mobile
        // field (Odoo 19+).
        final workMobile = _val(data['mobile_phone']);
        if (workMobile != null) {
          data['mobile'] = workMobile;
        } else {
          data['mobile'] ??= '';
        }

        // Same preference as job_title/work_phone: show the Employee's
        // private address (what the Private Information tab displays)
        // over the Contact's address, but only where it actually has a
        // value, so an employee with no private address set doesn't lose
        // the Contact's address in the UI. Read straight off `res.users`
        // (already fetched above) -- no separate `hr.employee` call, and
        // therefore no dependency on `hr.employee` access rights a plain
        // field-service account doesn't have.
        if (_hasPrivateAddressFields) {
          final privateStreet = _val(data['private_street']);
          if (privateStreet != null) data['street'] = privateStreet;
          final privateStreet2 = _val(data['private_street2']);
          if (privateStreet2 != null) data['street2'] = privateStreet2;
          final privateCity = _val(data['private_city']);
          if (privateCity != null) data['city'] = privateCity;
          final privateZip = _val(data['private_zip']);
          if (privateZip != null) data['zip'] = privateZip;
          final privateState = data['private_state_id'];
          if (privateState is List && privateState.isNotEmpty) {
            data['state_id'] = privateState;
          }
          final privateCountry = data['private_country_id'];
          if (privateCountry is List && privateCountry.isNotEmpty) {
            data['country_id'] = privateCountry;
          }
        }

        // The active account may have changed (a "Switch Accounts" or
        // logout called `resetState()`, bumping the generation) while the
        // `res.users`/`res.partner` round-trips above were still in
        // flight. A fresh `fetchUserProfile()` for the new account can
        // easily start and finish before this older, slower call does --
        // there is nothing that cancels it. Without this check, its
        // result would silently overwrite the correct new profile (in
        // memory AND in the on-disk `user_profile` cache) with the
        // outgoing account's name/avatar/email right after the switch
        // had already completed correctly -- exactly the "everything
        // else updates but the profile doesn't" symptom this guards
        // against.
        if (myGeneration != _sessionGeneration) return;

        _userData = data;
        final img = data['image_1920'];
        if (img != null && img is String && img.isNotEmpty && img != 'false') {
          try {
            _userAvatar = base64Decode(img);
          } catch (_) {}
        }

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKeyUser, jsonEncode(data));
      }
    } catch (e) {
      if (myGeneration == _sessionGeneration) {
        _error = 'Failed to fetch user profile: $e';
        _isConnectivityFailure = _isConnectivityError(e);
      }
    } finally {
      if (myGeneration == _sessionGeneration) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Loads the country list into [countries], updating [isLoadingCountries]; errors are ignored.
  Future<void> loadCountries() async {
    _isLoadingCountries = true;
    notifyListeners();

    try {
      _countries = await fetchCountries();
    } catch (e) {
    } finally {
      _isLoadingCountries = false;
      notifyListeners();
    }
  }

  /// Fetches `id`, `name` and `code` of all countries, ordered by name.
  Future<List<Map<String, dynamic>>> fetchCountries() async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.country',
        'method': 'search_read',
        'args': [],
        'kwargs': {
          'fields': ['id', 'name', 'code'],
          'order': 'name ASC',
        },
      });
      return result is List ? result.cast<Map<String, dynamic>>() : [];
    } catch (e) {
      rethrow;
    }
  }

  /// Loads the states of [countryId] into [states], updating [isLoadingStates]; errors are ignored.
  Future<void> loadStates(int countryId) async {
    _isLoadingStates = true;
    notifyListeners();

    try {
      _states = await fetchStates(countryId);
    } catch (e) {
    } finally {
      _isLoadingStates = false;
      notifyListeners();
    }
  }

  /// Fetches `id`, `name` and `code` of the states of [countryId], ordered by name.
  Future<List<Map<String, dynamic>>> fetchStates(int countryId) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.country.state',
        'method': 'search_read',
        'args': [
          [
            ['country_id', '=', countryId],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name', 'code'],
          'order': 'name ASC',
        },
      });
      return result is List ? result.cast<Map<String, dynamic>>() : [];
    } catch (e) {
      rethrow;
    }
  }

  /// Saves a new profile picture ([base64Image]) on the user.
  ///
  /// The local avatar is updated immediately. While offline (or after a
  /// connectivity failure) the change is queued for later; other errors are
  /// rethrown.
  Future<void> updateProfileImage(String base64Image) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null || session.userId == null) return;

      // Offline-first: queue and apply locally
      if (!_hasInternet) {
        _pendingUserUpdates['image_1920'] = base64Image;
        await _savePendingUpdates();
        // Apply locally for instant UI
        try {
          _userAvatar = base64Decode(base64Image);
        } catch (_) {}
        _userData ??= {};
        _userData!['image_1920'] = base64Image;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKeyUser, jsonEncode(_userData));
        notifyListeners();
        return;
      }

      await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'write',
        'args': [
          [session.userId],
          {'image_1920': base64Image},
        ],
        'kwargs': {},
      });

      // Apply the new photo to local state the instant the write
      // succeeds — the same optimistic update already done for the
      // offline and error-fallback paths below. Previously this success
      // path relied entirely on the fetchUserProfile() re-read to show
      // the new photo, so a slow or hiccuping refetch right after a
      // perfectly successful write (or a "read" response that omits/
      // empties image_1920) meant the write had gone through on the
      // server but the screen kept showing the old photo.
      try {
        _userAvatar = base64Decode(base64Image);
      } catch (_) {}
      _userData ??= {};
      _userData!['image_1920'] = base64Image;
      notifyListeners();

      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
      if (!_isConnectivityError(e)) {
        _error = 'Failed to update profile photo: $e';
        rethrow;
      }
      // Queue on connectivity failure too
      _pendingUserUpdates['image_1920'] = base64Image;
      await _savePendingUpdates();
      try {
        _userAvatar = base64Decode(base64Image);
      } catch (_) {}
      _userData ??= {};
      _userData!['image_1920'] = base64Image;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKeyUser, jsonEncode(_userData));
      notifyListeners();
    }
  }

  /// Writes a single [field] of the user's `res.partner` and refreshes the profile; errors are rethrown.
  Future<void> updateProfileField(String field, dynamic value) async {
    try {
      if (_userData == null) return;

      final partnerId = _userData!['partner_id'];
      if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
        throw Exception('Partner ID not found');
      }

      await OdooSessionManager.callKwWithCompany({
        'model': 'res.partner',
        'method': 'write',
        'args': [
          [partnerId[0]],
          {field: value},
        ],
        'kwargs': {},
      });

      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
      _error = 'Failed to update $field: $e';
      rethrow;
    }
  }

  /// Maps the generic address keys this screen uses to `res.users`'s
  /// private-address field names, so an edit can be mirrored there (see
  /// `hasPrivateAddressFields` above).
  Map<String, dynamic> _toPrivateAddressUpdates(
    Map<String, dynamic> addressData,
  ) {
    const keyMap = {
      'street': 'private_street',
      'street2': 'private_street2',
      'city': 'private_city',
      'zip': 'private_zip',
      'state_id': 'private_state_id',
      'country_id': 'private_country_id',
    };
    final out = <String, dynamic>{};
    addressData.forEach((key, value) {
      final mapped = keyMap[key];
      if (mapped != null) out[mapped] = value;
    });
    return out;
  }

  /// Saves the address in [addressData] on the user's partner.
  ///
  /// When the employee private-address fields exist, the address is also mirrored
  /// through `res.users`. Offline or on connectivity failure the edit is queued and
  /// applied locally; other errors are rethrown.
  Future<void> updateAddressFields(Map<String, dynamic> addressData) async {
    try {
      if (_userData == null) return;

      final partnerId = _userData!['partner_id'];
      if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
        throw Exception('Partner ID not found');
      }

      // The Employee's "Private Information" tab reads a wholly separate
      // `private_*` set of fields. Mirrored through `res.users`, NEVER
      // `hr.employee` directly: a plain field-service employee has no
      // model-level access to `hr.employee` at all (confirmed against
      // Odoo's own `hr/security/ir.model.access.csv`), only to `res.users`'s
      // own related fields -- whose write-back cascades into `hr.employee`
      // via Odoo's related-field inverse, which bypasses that model-level
      // ACL by design (the standard mechanism Odoo itself relies on for
      // self-service edits of otherwise-restricted employee data). Gated
      // purely on field existence, not on having a linked employee: if
      // there is none, the inverse is simply a no-op server-side, not an
      // error.
      final userAddressUpdates =
          _hasPrivateAddressFields ? _toPrivateAddressUpdates(addressData) : null;

      // Offline-first: queue and apply locally if no internet
      if (!_hasInternet) {
        _mergeInto(_pendingPartnerUpdates, addressData);
        if (userAddressUpdates != null) {
          _mergeInto(_pendingUserUpdates, userAddressUpdates);
        }
        await _savePendingUpdates();
        await _applyLocalUserUpdates(addressData);
        return;
      }

      await OdooSessionManager.callKwWithCompany({
        'model': 'res.partner',
        'method': 'write',
        'args': [
          [partnerId[0]],
          addressData,
        ],
        'kwargs': {},
      });

      if (userAddressUpdates != null) {
        final session = await OdooSessionManager.getCurrentSession();
        if (session != null && session.userId != null) {
          await OdooSessionManager.callKwWithCompany({
            'model': 'res.users',
            'method': 'write',
            'args': [
              [session.userId],
              userAddressUpdates,
            ],
            'kwargs': {},
          });
        }
      }

      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
      if (!_isConnectivityError(e)) {
        _error = 'Failed to update address: $e';
        rethrow;
      }
      // Queue on connectivity failure and update local cache
      _mergeInto(_pendingPartnerUpdates, addressData);
      if (_hasPrivateAddressFields) {
        _mergeInto(_pendingUserUpdates, _toPrivateAddressUpdates(addressData));
      }
      await _savePendingUpdates();
      await _applyLocalUserUpdates(addressData);
    }
  }

  /// Best-effort mirror of a job_title edit straight onto
  /// `hr.employee.job_title`, used only when `res.users.job_title` itself
  /// can't carry the write (see `canWriteEmployeeJobTitle`).
  ///
  /// This only succeeds for a user in HR's "Officer" group
  /// (`hr.group_hr_user`) -- a plain field-service employee has no
  /// model-level access to `hr.employee` at all. Its failure is swallowed
  /// rather than surfaced or queued for retry: `res.partner.function`
  /// already carries the same edit (written alongside this, from the
  /// caller) for every other account, so this is a bonus sync onto the
  /// Employees app for privileged users, not a requirement for the save to
  /// have succeeded -- and retrying a permissions failure later changes
  /// nothing.
  Future<void> writeEmployeeJobTitleBestEffort(String value) async {
    try {
      if (_userData == null || !_hasInternet) return;
      final employeeId = _userData!['employee_id'];
      if (employeeId is! List || employeeId.isEmpty || employeeId[0] == null) {
        return;
      }

      await OdooSessionManager.callKwWithCompany({
        'model': 'hr.employee',
        'method': 'write',
        'args': [
          [employeeId[0]],
          {'job_title': value},
        ],
        'kwargs': {},
      });

      await fetchUserProfile(forceRefresh: true);
    } catch (_) {
      // Most commonly an AccessError for a non-HR-officer account.
    }
  }

  /// Update multiple profile fields at once (on res.users)
  Future<void> updateProfileFields(Map<String, dynamic> updates) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null || session.userId == null) {
        throw Exception('No active session');
      }

      if (!_hasInternet) {
        _mergeInto(_pendingUserUpdates, updates);
        await _savePendingUpdates();
        await _applyLocalUserUpdates(updates);
        return;
      }

      await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'write',
        'args': [
          [session.userId],
          updates,
        ],
        'kwargs': {},
      });

      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
      if (!_isConnectivityError(e)) {
        _error = 'Failed to update profile: $e';
        rethrow;
      }
      // Queue on connectivity failure and update local cache for smooth UX
      _mergeInto(_pendingUserUpdates, updates);
      await _savePendingUpdates();
      await _applyLocalUserUpdates(updates);
    }
  }

  /// Load the related company (parent_id) for the user's partner
  Future<Map<String, dynamic>?> loadRelatedCompany() async {
    try {
      if (_userData == null) return null;

      final partnerId = _userData!['partner_id'];
      if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
        return null;
      }

      final res = await OdooSessionManager.callKwWithCompany({
        'model': 'res.partner',
        'method': 'read',
        'args': [
          [partnerId[0]],
        ],
        'kwargs': {
          'fields': ['parent_id'],
        },
      });

      if (res is List && res.isNotEmpty) {
        final row = res.first as Map<String, dynamic>;
        if (row['parent_id'] is List &&
            (row['parent_id'] as List).length >= 2 &&
            row['parent_id'][0] != null) {
          return {
            'id': row['parent_id'][0],
            'name': row['parent_id'][1]?.toString(),
          };
        }
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Update the related company (parent_id) for the user's partner
  Future<void> updateRelatedCompany(int? companyId) async {
    try {
      if (_userData == null) return;

      final partnerId = _userData!['partner_id'];
      if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
        throw Exception('Partner ID not found');
      }

      await OdooSessionManager.callKwWithCompany({
        'model': 'res.partner',
        'method': 'write',
        'args': [
          [partnerId[0]],
          {'parent_id': companyId ?? false},
        ],
        'kwargs': {},
      });

      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
      _error = 'Failed to update related company: $e';
      rethrow;
    }
  }

  /// Format address fields into a single display string
  String formatAddress(Map<String, dynamic> data) {
    final parts = [
      if (data['street'] != null &&
          data['street'].toString().isNotEmpty &&
          data['street'].toString().toLowerCase() != 'false')
        data['street'],
      if (data['street2'] != null &&
          data['street2'].toString().isNotEmpty &&
          data['street2'].toString().toLowerCase() != 'false')
        data['street2'],
      if (data['city'] != null &&
          data['city'].toString().isNotEmpty &&
          data['city'].toString().toLowerCase() != 'false')
        data['city'],
      if (data['state_id'] is List &&
          data['state_id'].length > 1 &&
          data['state_id'][1] != null &&
          data['state_id'][1].toString().isNotEmpty &&
          data['state_id'][1].toString().toLowerCase() != 'false')
        data['state_id'][1],
      if (data['zip'] != null &&
          data['zip'].toString().isNotEmpty &&
          data['zip'].toString().toLowerCase() != 'false')
        data['zip'],
      if (data['country_id'] is List &&
          data['country_id'].length > 1 &&
          data['country_id'][1] != null &&
          data['country_id'][1].toString().isNotEmpty &&
          data['country_id'][1].toString().toLowerCase() != 'false')
        data['country_id'][1],
    ];
    return parts.isNotEmpty ? parts.join(', ') : 'No address set';
  }

  /// Empties the state list (e.g. when the country selection is cleared).
  void clearStates() {
    _states = [];
    notifyListeners();
  }

  /// Signs out through [SessionService.logout] (session, saved accounts,
  /// passwords and session ids), then clears the remaining preferences except
  /// the database last signed into on each server.
  Future<void> logout() async {
    try {
      await SessionService.instance.logout();
      final prefs = await SharedPreferences.getInstance();
      await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);
    } catch (e) {
      _error = 'Logout failed: $e';
      rethrow;
    }
  }

  /// Cancels the connectivity subscription.
  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }

  /// Reset provider state to initial values (called when cache is cleared)
  void resetState() {
    // Invalidates any `fetchUserProfile()` call still in flight for the
    // outgoing account -- see the generation check in that method.
    _sessionGeneration++;
    _isLoading = true;
    _userData = null;
    _userAvatar = null;
    _error = null;
    _hasInternet = true;
    _countries = [];
    _states = [];
    _isLoadingCountries = false;
    _isLoadingStates = false;
    // Queued offline edits belong to the account that made them. Left in
    // place, the next connectivity change replayed them as res.users /
    // res.partner writes against whichever account was active by then —
    // i.e. edits made in one database landing on another database's user.
    _pendingUserUpdates.clear();
    _pendingPartnerUpdates.clear();
    // Whether `res.partner.mobile` exists is a per-server fact (it's gone
    // in Odoo 19), so it must be re-probed for the incoming account.
    resetMobileFieldDetection();
    // Same reasoning for HR's job_title/work_phone -- HR may be installed
    // on one account's database and not another's.
    resetHrFieldDetection();
    // The incoming account may be on a different Odoo version entirely.
    _serverMajorVersion = null;
    notifyListeners();
  }

  /// Expose sync status and manual trigger for UI
  bool get hasPendingUpdates =>
      _pendingUserUpdates.isNotEmpty || _pendingPartnerUpdates.isNotEmpty;

  /// Manually triggers replay of queued offline edits.
  Future<void> processPendingUpdates() => _processPendingUpdates();

  // ---------- Offline helpers ----------

  /// True only for genuine connectivity failures -- a dropped connection,
  /// DNS failure, or timeout mid-request. Used to decide whether a failed
  /// save should be queued for automatic retry (the offline-first UX this
  /// class is built around) or surfaced as a real error.
  ///
  /// The write methods below used to treat *every* exception this way,
  /// including the server actively rejecting the write (a validation
  /// error, a field the connected Odoo version doesn't accept, an access
  /// rule denying a non-admin user permission to write their own
  /// email/name) -- the update was queued locally and applied to
  /// `_userData` optimistically, so the UI showed "Profile updated
  /// successfully" and the field visibly changed, while the server never
  /// actually received it. Reopening the profile (or the next
  /// fetchUserProfile) would show the old value again, which is exactly
  /// what "profile updates aren't working" looks like from the outside --
  /// the app was reporting success while quietly discarding the change on
  /// any non-network failure.
  bool _isConnectivityError(Object e) {
    if (e is SocketException || e is TimeoutException) return true;
    final s = e.toString().toLowerCase();
    return s.contains('socketexception') ||
        s.contains('timeout') ||
        s.contains('connection refused') ||
        s.contains('network is unreachable') ||
        s.contains('failed host lookup') ||
        s.contains('connection reset');
  }

  /// Copies all entries of [src] into [target], overwriting existing keys.
  void _mergeInto(Map<String, dynamic> target, Map<String, dynamic> src) {
    for (final e in src.entries) {
      target[e.key] = e.value;
    }
  }

  /// Restores queued offline edits from disk; failures are ignored.
  Future<void> _loadPendingUpdates() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final u = prefs.getString(_cacheKeyPendingUserUpdates);
      final p = prefs.getString(_cacheKeyPendingPartnerUpdates);
      if (u != null && u.isNotEmpty) {
        _pendingUserUpdates = Map<String, dynamic>.from(jsonDecode(u));
      }
      if (p != null && p.isNotEmpty) {
        _pendingPartnerUpdates = Map<String, dynamic>.from(jsonDecode(p));
      }
    } catch (e) {
    }
  }

  /// Persists the queued offline edits to disk; failures are ignored.
  Future<void> _savePendingUpdates() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKeyPendingUserUpdates,
        jsonEncode(_pendingUserUpdates),
      );
      await prefs.setString(
        _cacheKeyPendingPartnerUpdates,
        jsonEncode(_pendingPartnerUpdates),
      );
    } catch (e) {
    }
  }

  /// Sends queued `res.users` and `res.partner` edits to the server, clears them on success and refreshes the profile.
  ///
  /// On any failure the edits stay queued for the next attempt.
  Future<void> _processPendingUpdates() async {
    if (_pendingUserUpdates.isEmpty && _pendingPartnerUpdates.isEmpty) return;
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null || session.userId == null) return;

      if (_pendingUserUpdates.isNotEmpty) {
        await OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'write',
          'args': [
            [session.userId],
            _pendingUserUpdates,
          ],
          'kwargs': {},
        });
        _pendingUserUpdates.clear();
      }

      // Apply partner pending
      if (_userData != null && _pendingPartnerUpdates.isNotEmpty) {
        final partnerId = _userData!['partner_id'];
        if (partnerId is List && partnerId.isNotEmpty) {
          // Normalize any legacy keys before sending
          final normalized = _normalizePartnerUpdates(_pendingPartnerUpdates);
          final toSend = await _preparePartnerUpdatesForServer(normalized);
          if (toSend.isNotEmpty) {
            await OdooSessionManager.callKwWithCompany({
              'model': 'res.partner',
              'method': 'write',
              'args': [
                [partnerId[0]],
                toSend,
              ],
              'kwargs': {},
            });
          }
          await _writeWorkMobile(normalized);
          _pendingPartnerUpdates.clear();
        }
      }

      await _savePendingUpdates();
      await fetchUserProfile(forceRefresh: true);
    } catch (e) {
    }
  }

  /// Applies [updates] to the in-memory profile and the disk cache so the UI reflects an edit that is only queued.
  Future<void> _applyLocalUserUpdates(Map<String, dynamic> updates) async {
    try {
      if (_userData == null) return;
      updates.forEach((key, value) {
        _userData![key] = value;
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKeyUser, jsonEncode(_userData));
      notifyListeners();
    } catch (e) {
    }
  }
}
