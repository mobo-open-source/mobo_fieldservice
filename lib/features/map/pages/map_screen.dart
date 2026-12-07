import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:math' as math;

import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../shared/widgets/pagination/pagination_controls.dart';
import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../../dashboard/model/dashboard_task_model.dart';
import '../provider/map_provider.dart';
import '../widgets/map_list_task_card.dart';
import '../widgets/map_nav_widgets.dart';
import '../widgets/map_pin.dart';
import '../widgets/map_task_card.dart';
import '../widgets/map_top_bar.dart';
import 'package:mobo_feild_service/core/const/map_endpoints.dart';

/// Map tab of the app: shows the user's tasks as pins on an OpenStreetMap map, or as a paginated list.
///
/// Supports clustering of nearby pins, a bottom sheet for the selected pin and
/// in-app turn-by-turn style navigation, with a hand-off to Google Maps when
/// in-app navigation is not possible. All state lives in [MapProvider].
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

/// State for [MapScreen]; owns the map controller, the bottom-sheet animation and the camera bookkeeping.
class _MapScreenState extends State<MapScreen>
    with SingleTickerProviderStateMixin {
  /// Controller used to move, rotate and fit the map camera.
  final MapController _mapController = MapController();
  /// Controller for the search field shown in list mode.
  final TextEditingController _searchController = TextEditingController();
  /// Drives the slide-in/slide-out of the selected-cluster bottom sheet.
  late final AnimationController _sheetAnim;
  /// Slide offset animation (from below the screen to its resting place) for the bottom sheet.
  late final Animation<Offset> _sheetSlide;

  /// Cached provider reference so the listener can be removed in [dispose] without a context.
  MapProvider? _providerRef;
  /// Last user position the camera was moved to while navigating, to avoid redundant camera moves.
  LatLng? _lastFollowedPos;
  /// Whether the arrival dialog has already been shown for the current navigation session.
  bool _arrivalShown = false;

  /// Camera state mirrored here so pins can regroup when zooming and the
  /// compass button can show when the map is rotated.
  double _zoom = 13;
  /// Current map rotation in degrees, used to show and orient the compass button.
  double _rotation = 0;

  /// Frames all pins once the tasks are placed (and again as late ones are
  /// placed) -- but only until the user moves the map themselves.
  bool _userMovedMap = false;
  /// Number of clusters present the last time all pins were framed; a change triggers another auto-fit.
  int _lastFitCount = 0;

  @override
  void initState() {
    super.initState();
    _sheetAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _sheetSlide = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _sheetAnim, curve: Curves.easeOutCubic));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final provider = context.read<MapProvider>();
      _providerRef = provider;
      provider.addListener(_onProviderChange);
      if (provider.state == MapLoadState.idle) provider.load();
    });
  }

  /// Reacts to [MapProvider] updates outside the widget tree.
  ///
  /// While navigating, follows the user's position with the camera and shows the
  /// arrival dialog once; otherwise resets the follow state. Also resets the
  /// auto-fit state whenever the data is reloading.
  void _onProviderChange() {
    final provider = _providerRef;
    if (provider == null || !mounted) return;

    if (provider.isNavigating && provider.userLatLng != null) {
      final p = provider.userLatLng!;
      if (_lastFollowedPos == null ||
          _lastFollowedPos!.latitude != p.latitude ||
          _lastFollowedPos!.longitude != p.longitude) {
        _lastFollowedPos = p;
        try {
          _mapController.move(p, 17);
        } catch (_) {}
      }
      if (provider.arrived && !_arrivalShown) {
        _arrivalShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showArrivalDialog(provider);
        });
      }
    } else {
      _lastFollowedPos = null;
      _arrivalShown = false;
    }

    // A reload starts from a fresh view of all pins.
    if (provider.state != MapLoadState.loaded) {
      _userMovedMap = false;
      _lastFitCount = 0;
    }
  }

  /// Shows a non-dismissible "You've arrived" dialog; confirming it stops navigation.
  void _showArrivalDialog(MapProvider provider) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => CommonDialog(
        title: "You've arrived",
        message: provider.navTask?.partnerAddress.isNotEmpty == true
            ? provider.navTask!.partnerAddress
            : 'You are at the destination.',
        icon: HugeIcons.strokeRoundedLocationCheck01,
        topIconCentered: true,
        primaryLabel: 'Done',
        onPrimary: () {
          Navigator.of(ctx).pop();
          provider.stopNavigation();
        },
      ),
    );
  }

  @override
  void dispose() {
    _providerRef?.removeListener(_onProviderChange);
    _sheetAnim.dispose();
    _searchController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  /// Selects [cluster] in the provider (or clears the selection when null) and slides the bottom sheet in or out accordingly.
  void _selectCluster(TaskCluster? cluster, MapProvider provider) {
    provider.selectCluster(cluster);
    if (cluster != null) {
      _sheetAnim.forward();
    } else {
      _sheetAnim.reverse();
    }
  }

  /// Switches to map mode and centres on [task]'s pin, opening its cluster sheet.
  ///
  /// Does nothing when the task has no finite coordinates. The camera move is
  /// deferred to after the frame so the map is mounted when switching from list mode.
  void _jumpToTask(DashboardTask task, MapProvider provider) {
    provider.setViewMode(MapViewMode.map);

    final lat = task.partnerLat;
    final lng = task.partnerLng;
    if (!lat.isFinite || !lng.isFinite) return;

    final cluster = provider.clusters.firstWhere(
      (c) => c.tasks.any((t) => t.id == task.id),
      orElse: () => TaskCluster(
        position: LatLng(lat, lng),
        tasks: [task],
      ),
    );

    final pos = cluster.position;
    if (!pos.latitude.isFinite || !pos.longitude.isFinite) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _mapController.move(pos, 15);
      } catch (_) {}
      _selectCluster(cluster, provider);
    });
  }

  /// Builds the screen for the current [MapLoadState].
  ///
  /// Also consumes a pending "jump to task" request from the provider (set when
  /// another screen asks to show a task on the map) once the data is loaded.
  @override
  Widget build(BuildContext context) {
    return Consumer<MapProvider>(
      builder: (context, provider, _) {
        if (provider.state == MapLoadState.loaded &&
            provider.pendingJumpTaskId != null) {
          final taskId = provider.pendingJumpTaskId!;
          final matches = provider.tasks.where((t) => t.id == taskId);
          if (matches.isNotEmpty) {
            final task = matches.first;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                provider.setPendingJumpTaskId(null);
                _jumpToTask(task, provider);
              }
            });
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) provider.setPendingJumpTaskId(null);
            });
          }
        }

        switch (provider.state) {
          case MapLoadState.idle:
          case MapLoadState.loading:
            return _buildLoading();
          case MapLoadState.permissionDenied:
            return _buildPermissionDenied(provider);
          case MapLoadState.error:
            return _buildError(provider);
          case MapLoadState.loaded:
            return provider.isListMode
                ? _buildListView(provider)
                : _buildMapView(provider);
        }
      },
    );
  }

  // ── Loading / error / permission

  /// Builds the centred loader shown while tasks and location are loading.
  Widget _buildLoading() {
    return const Center(
      child: MoboLoader(color: primaryColor),
    );
  }

  /// Builds the placeholder shown when location permission is missing, with a retry button.
  Widget _buildPermissionDenied(MapProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedLocation01,
              size: 64,
              color: Colors.grey[400]!,
            ),
            const SizedBox(height: 16),
            const Text(
              'Location Access Required',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Enable location permission to view nearby tasks on the map.',
              style: TextStyle(color: Colors.grey[600], fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: provider.refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds the generic error placeholder with a retry button.
  Widget _buildError(MapProvider provider) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline_rounded, size: 64, color: Colors.red[300]),
          const SizedBox(height: 12),
          const Text('Something went wrong', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: provider.refresh,
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryColor,
              foregroundColor: Colors.white,
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  // ── Map view

  /// Builds the interactive map with its pins, route, overlays, controls and bottom sheets.
  ///
  /// Overlays switch between browsing mode (top bar, cluster sheet) and
  /// navigation mode (banner and bottom bar).
  Widget _buildMapView(MapProvider provider) {
    final userLatLng = provider.userLatLng!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final clusters = provider.clusters;
    final isNav = provider.isNavigating;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: userLatLng,
            initialZoom: 13,
            minZoom: 4,
            maxZoom: 18,
            onTap: (tap, pos) {
              if (!isNav) _selectCluster(null, provider);
            },
            onPositionChanged: (camera, hasGesture) {
              if (hasGesture) _userMovedMap = true;
              // Rebuild only for a real change, not on every drag frame.
              if ((camera.zoom - _zoom).abs() >= 0.4 ||
                  (camera.rotation - _rotation).abs() >= 1) {
                final zoom = camera.zoom;
                final rotation = camera.rotation;
                // Deferred: the camera can change while the map is building.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  setState(() {
                    _zoom = zoom;
                    _rotation = rotation;
                  });
                });
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: MapEndpoints.tileUrlTemplate,
              // OpenStreetMap's tile policy asks for an identifying agent.
              userAgentPackageName: 'com.cybrosys.mobo_feild_service',
              // Sharper tiles on high-density screens.
              retinaMode: RetinaMode.isHighDensity(context),
              // A dark-mode look for the (light) OSM tiles.
              tileBuilder: isDark ? _darkTileBuilder : null,
              tileDisplay: const TileDisplay.fadeIn(),
            ),
            // GPS accuracy: the real uncertainty around the user's dot.
            if (provider.userAccuracy != null)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: userLatLng,
                    radius: provider.userAccuracy!.clamp(8.0, 400.0),
                    useRadiusInMeter: true,
                    color: const Color(0xFF2563EB).withValues(alpha: 0.10),
                    borderColor:
                        const Color(0xFF2563EB).withValues(alpha: 0.35),
                    borderStrokeWidth: 1,
                  ),
                ],
              ),
            if (provider.routePoints.isNotEmpty)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: provider.routePoints,
                    color: primaryColor,
                    strokeWidth: isNav ? 6 : 4.5,
                    // White edge so the route stands out on any map colour.
                    borderColor: Colors.white,
                    borderStrokeWidth: 2.5,
                    strokeCap: StrokeCap.round,
                    strokeJoin: StrokeJoin.round,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                if (!isNav) ..._buildPinMarkers(clusters, provider),
                if (isNav && provider.navDestination != null)
                  _buildDestinationMarker(provider.navDestination!),
                _buildUserMarker(
                    userLatLng,
                    heading: isNav
                        ? provider.userHeading
                        : provider.movingHeading),
              ],
            ),
            // OpenStreetMap's licence requires a credit, but it needn't sit
            // on the map as text: a small info button opens it instead.
            Align(
              alignment: Alignment.bottomLeft,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: _MapCreditButton(isDark: isDark),
                ),
              ),
            ),
          ],
        ),

        // First view: show every pin, once, until the user takes over.
        Builder(builder: (_) {
          _maybeAutoFit(provider, isNav);
          return const SizedBox.shrink();
        }),

        // Addresses still being placed (the public geocoder is slow).
        if (!isNav && provider.isLocating)
          Positioned(
            top: 76,
            left: 0,
            right: 0,
            child: Center(child: _LocatingChip(provider: provider, isDark: isDark)),
          ),

        // Top bar (hidden in nav mode)
        if (!isNav)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: MapTopBar(provider: provider, isDark: isDark),
          ),

        // Nav banner
        if (isNav)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: MapNavTopBanner(
              task: provider.navTask,
              distanceMeters: provider.routeDistanceMeters,
              durationSeconds: provider.routeDurationSeconds,
              isDark: isDark,
              onClose: () => provider.stopNavigation(),
            ),
          ),

        // Map controls: compass (when rotated), show all, my location
        AnimatedPositioned(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          bottom: isNav
              ? 110
              : (provider.selectedCluster != null ? 280 : 24),
          right: 16,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_rotation.abs() >= 1) ...[
                _mapControl(
                  tag: 'map_compass',
                  isDark: isDark,
                  onPressed: () {
                    try {
                      _mapController.rotate(0);
                    } catch (_) {}
                  },
                  child: Transform.rotate(
                    angle: -_rotation * math.pi / 180,
                    child: const Icon(Icons.navigation_rounded),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (!isNav && clusters.isNotEmpty) ...[
                _mapControl(
                  tag: 'map_fit',
                  isDark: isDark,
                  onPressed: () => _fitAll(provider),
                  child: const Icon(Icons.zoom_out_map_rounded),
                ),
                const SizedBox(height: 10),
              ],
              _mapControl(
                tag: 'map_locate',
                isDark: isDark,
                onPressed: () {
                  _userMovedMap = true;
                  try {
                    _mapController.move(userLatLng, isNav ? 17 : 15);
                  } catch (_) {}
                },
                child: const Icon(Icons.my_location_rounded),
              ),
            ],
          ),
        ),

        // Nav bottom bar
        if (isNav)
          Positioned(
            left: 12,
            right: 12,
            bottom: 16,
            child: MapNavBottomBar(
              isDark: isDark,
              onStop: () => provider.stopNavigation(),
              onExternal: () => _openExternalNav(provider),
            ),
          ),

        // Cluster bottom sheet
        if (!isNav)
          SlideTransition(
            position: _sheetSlide,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: provider.selectedCluster != null
                  ? MapClusterSwiper(
                      tasks: provider.selectedCluster!.tasks,
                      isDark: isDark,
                      onClose: () => _selectCluster(null, provider),
                      onStartNavigation: (task) =>
                          _startNavigation(task, provider),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }

  // ── List view

  /// Builds the list mode: top bar, search field, pagination and the task cards.
  Widget _buildListView(MapProvider provider) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: MapTopBar(provider: provider, isDark: isDark),
        ),
        const SizedBox(height: 8),

        // Search bar
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: MoboSearchBar(
            controller: _searchController, 
            hintText: 'Search tasks by name...',
            onChanged: provider.setSearchQuery,
          ),
        ),

        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (provider.filteredTasks.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: PaginationControls(
                      canGoToPreviousPage: provider.currentPage > 1,
                      canGoToNextPage:
                          provider.currentPage < provider.totalPages,
                      onPreviousPage: () =>
                          provider.setPage(provider.currentPage - 1),
                      onNextPage: () =>
                          provider.setPage(provider.currentPage + 1),
                      paginationText: provider.paginationText,
                      isDark: isDark,
                      showArrows: provider.totalPages > 1,
                      theme: Theme.of(context),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),

        // Task list
        Expanded(
          child: provider.paginatedTasks.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        provider.searchQuery.isNotEmpty
                            ? Icons.search_off_rounded
                            : Icons.location_off_outlined,
                        size: 56,
                        color: isDark ? Colors.white24 : Colors.black26,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        provider.searchQuery.isNotEmpty
                            ? 'No results match your search'
                            : 'No tasks found',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white38 : Colors.black45,
                        ),
                      ),
                      if (provider.searchQuery.isEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'No tasks assigned to you have locations',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white24 : Colors.black38,
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: provider.paginatedTasks.length,
                  separatorBuilder: (_, i) => const SizedBox(height: 10),
                  itemBuilder: (context, i) => MapListTaskCard(
                    task: provider.paginatedTasks[i],
                    isDark: isDark,
                    onLocate: () =>
                        _jumpToTask(provider.paginatedTasks[i], provider),
                  ),
                ),
        ),
      ],
    );
  }

  // ── Camera helpers

  /// Builds one of the small round floating buttons stacked at the map's right edge.
  Widget _mapControl({
    required String tag,
    required bool isDark,
    required VoidCallback onPressed,
    required Widget child,
  }) {
    return FloatingActionButton.small(
      heroTag: tag,
      onPressed: onPressed,
      backgroundColor: isDark ? AppColors.cardDark : Colors.white,
      foregroundColor: primaryColor,
      elevation: 4,
      child: child,
    );
  }

  /// Dark look for light OSM tiles: invert, rotate hue back (so water stays
  /// blue and roads keep their colour family), and dim slightly.
  static const _darkTileMatrix = <double>[
    0.488, -1.216, -0.122, 0, 217, //
    -0.362, -0.366, -0.122, 0, 217, //
    -0.362, -1.216, 0.728, 0, 217, //
    0, 0, 0, 1, 0,
  ];

  /// Tile builder that applies [_darkTileMatrix] to each map tile for dark theme.
  Widget _darkTileBuilder(BuildContext context, Widget tile, TileImage image) {
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(_darkTileMatrix),
      child: tile,
    );
  }

  /// Frames every task pin and the user.
  void _fitAll(MapProvider provider) {
    final points = <LatLng>[
      for (final c in provider.clusters) c.position,
      if (provider.userLatLng != null) provider.userLatLng!,
    ];
    if (points.isEmpty) return;
    try {
      if (points.length == 1) {
        _mapController.move(points.first, 15);
      } else {
        _mapController.fitCamera(
          CameraFit.coordinates(
            coordinates: points,
            padding: const EdgeInsets.fromLTRB(48, 120, 48, 150),
            maxZoom: 16,
          ),
        );
      }
    } catch (_) {}
  }

  /// Frames all pins once when they first appear (and again when more are placed).
  ///
  /// Skipped in navigation, while a pin is selected, or after the user has moved
  /// the map themselves.
  void _maybeAutoFit(MapProvider provider, bool isNav) {
    final count = provider.clusters.length;
    if (isNav || _userMovedMap || count == 0 || count == _lastFitCount) return;
    if (provider.selectedCluster != null) return;
    _lastFitCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_userMovedMap) _fitAll(provider);
    });
  }

  // ── Marker builders

  /// Pins for the task locations. Locations that would overlap on screen at
  /// the current zoom are merged into one numbered bubble, which zooms in on
  /// them when tapped; the selected pin is never merged away.
  List<Marker> _buildPinMarkers(
    List<TaskCluster> clusters,
    MapProvider provider,
  ) {
    final selected = provider.selectedCluster;
    bool isSel(TaskCluster c) =>
        selected != null &&
        selected.position.latitude == c.position.latitude &&
        selected.position.longitude == c.position.longitude;

    final groups = <List<TaskCluster>>[];
    final centers = <Offset>[];
    final scale = 256 * math.pow(2, _zoom);
    Offset project(LatLng p) {
      final sinLat = math.sin(p.latitude * math.pi / 180).clamp(-0.9999, 0.9999);
      final x = (p.longitude + 180) / 360 * scale;
      final y = (0.5 - math.log((1 + sinLat) / (1 - sinLat)) / (4 * math.pi)) * scale;
      return Offset(x, y);
    }

    const mergeDistancePx = 44.0;
    for (final c in clusters) {
      final pos = project(c.position);
      var merged = false;
      if (_zoom < 16 && !isSel(c)) {
        for (var i = 0; i < groups.length; i++) {
          if (groups[i].any(isSel)) continue;
          if ((centers[i] - pos).distance <= mergeDistancePx) {
            final n = groups[i].length;
            centers[i] = Offset(
              (centers[i].dx * n + pos.dx) / (n + 1),
              (centers[i].dy * n + pos.dy) / (n + 1),
            );
            groups[i].add(c);
            merged = true;
            break;
          }
        }
      }
      if (!merged) {
        groups.add([c]);
        centers.add(pos);
      }
    }

    return [
      for (final g in groups)
        if (g.length == 1)
          _buildClusterMarker(g.first, provider)
        else
          _buildGroupMarker(g),
    ];
  }

  /// Builds a numbered bubble for several overlapping clusters, placed at their average position.
  ///
  /// Tapping it zooms the camera to fit all the grouped pins.
  Marker _buildGroupMarker(List<TaskCluster> group) {
    final points = group.map((c) => c.position).toList();
    final total = group.fold<int>(0, (n, c) => n + c.tasks.length);
    final approx = group.any((c) => c.tasks.any((t) => t.locationApproximate));
    final center = LatLng(
      points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length,
      points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length,
    );
    return Marker(
      point: center,
      width: 46,
      height: 46,
      child: GestureDetector(
        onTap: () {
          _userMovedMap = true;
          try {
            _mapController.fitCamera(
              CameraFit.coordinates(
                coordinates: points,
                padding: const EdgeInsets.all(80),
                maxZoom: 17,
              ),
            );
          } catch (_) {}
        },
        child: MapGroupBubble(count: total, approximate: approx),
      ),
    );
  }

  /// Builds the user's location dot at [pos], with a direction cone when [heading] is known.
  Marker _buildUserMarker(LatLng pos, {double? heading}) {
    return Marker(
      point: pos,
      width: 64,
      height: 64,
      child: MapUserDot(heading: heading),
    );
  }

  /// Builds the destination pin shown at [pos] during navigation.
  Marker _buildDestinationMarker(LatLng pos) {
    return Marker(
      point: pos,
      width: 40,
      height: 50,
      alignment: const Alignment(0, -1),
      child: const MapPinShape(
        isSelected: true,
        child: MapDestinationPinChild(),
      ),
    );
  }

  /// Builds the pin for a single [cluster], with a count badge when it holds several tasks.
  ///
  /// Tapping it selects the cluster and zooms in on it.
  Marker _buildClusterMarker(TaskCluster cluster, MapProvider provider) {
    final isSelected = provider.selectedCluster?.position.latitude ==
            cluster.position.latitude &&
        provider.selectedCluster?.position.longitude ==
            cluster.position.longitude;
    final count = cluster.tasks.length;

    return Marker(
      point: cluster.position,
      width: isSelected ? 56 : 48,
      height: isSelected ? 70 : 60,
      alignment: const Alignment(0, -1),
      child: GestureDetector(
        onTap: () {
          _selectCluster(cluster, provider);
          _mapController.move(cluster.position, 15);
        },
        child: AnimatedScale(
          scale: isSelected ? 1.1 : 1.0,
          duration: const Duration(milliseconds: 200),
          child: MapPinShape(
            isSelected: isSelected,
            badge: count > 1 ? count : null,
            approximate: cluster.tasks.any((t) => t.locationApproximate),
            child: MapClusterPinChild(isSelected: isSelected),
          ),
        ),
      ),
    );
  }

  // ── Navigation helpers

  /// Starts in-app navigation to [task] and handles the outcome.
  ///
  /// On success the bottom sheet closes and the camera moves to the destination;
  /// for every failure case an explanatory dialog offers Google Maps instead.
  Future<void> _startNavigation(DashboardTask task, MapProvider provider) async {
    final result = await provider.startNavigation(task);
    if (!mounted) return;
    switch (result) {
      case NavStartResult.ok:
        _sheetAnim.reverse();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final lat = task.partnerLat;
          final lng = task.partnerLng;
          if (!lat.isFinite || !lng.isFinite) return;
          try {
            _mapController.move(LatLng(lat, lng), 17);
          } catch (_) {}
        });
        return;
      case NavStartResult.noCoords:
        _offerExternalNav(
          task,
          title: 'In-app navigation unavailable',
          message: task.partnerAddress.isNotEmpty
              ? 'This task has no precise coordinates. You can navigate to this location using Google Maps.'
              : 'This task has no location data.',
        );
        return;
      case NavStartResult.noUserLocation:
        _offerExternalNav(
          task,
          title: 'Your location is unavailable',
          message:
              'We couldn\'t get your current position. You can still navigate to this location using Google Maps.',
        );
        return;
      case NavStartResult.routeUnavailable:
        _offerExternalNav(
          task,
          title: 'No route found',
          message:
              'We couldn\'t plot a route to this location right now. You can navigate to this location using Google Maps.',
        );
        return;
    }
  }

  /// Shows a dialog explaining why in-app navigation failed ([title] and [message]).
  ///
  /// Offers to open Google Maps when the task has coordinates or an address,
  /// otherwise only an OK button.
  void _offerExternalNav(
    DashboardTask task, {
    required String title,
    required String message,
  }) {
    final hasAnyLocation = (task.partnerLat.isFinite &&
            task.partnerLng.isFinite &&
            task.partnerLat != 0.0 &&
            task.partnerLng != 0.0) ||
        task.partnerAddress.isNotEmpty;
    showDialog<void>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: title,
        message: message,
        icon: HugeIcons.strokeRoundedMapsLocation01,
        topIconCentered: true,
        primaryLabel: hasAnyLocation ? 'Google Maps' : 'OK',
        onPrimary: () {
          Navigator.of(ctx).pop();
          if (hasAnyLocation) _launchExternalNav(task);
        },
        secondaryLabel: hasAnyLocation ? 'Cancel' : null,
        onSecondary: hasAnyLocation ? () => Navigator.of(ctx).pop() : null,
      ),
    );
  }

  /// Opens external turn-by-turn navigation to [task].
  ///
  /// Prefers the `google.navigation:` intent when coordinates exist, falls back to
  /// a Google Maps directions URL, and finally to the address text when there are
  /// no usable coordinates.
  Future<void> _launchExternalNav(DashboardTask task) async {
    Uri uri;
    final lat = task.partnerLat;
    final lng = task.partnerLng;
    final hasCoords = lat.isFinite && lng.isFinite && (lat != 0.0 || lng != 0.0);
    if (hasCoords) {
      uri = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        return;
      }
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');
    } else if (task.partnerAddress.isNotEmpty) {
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1&destination=${Uri.encodeComponent(task.partnerAddress)}');
    } else {
      return;
    }
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  /// Opens external navigation to the task currently being navigated.
  ///
  /// Same strategy as [_launchExternalNav], but reads the task from the provider
  /// and treats a zero latitude or longitude as missing coordinates.
  Future<void> _openExternalNav(MapProvider provider) async {
    final task = provider.navTask;
    if (task == null) return;
    Uri uri;
    if (task.partnerLat != 0.0 && task.partnerLng != 0.0) {
      uri = Uri.parse(
          'google.navigation:q=${task.partnerLat},${task.partnerLng}&mode=d');
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        return;
      }
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1&destination=${task.partnerLat},${task.partnerLng}');
    } else if (task.partnerAddress.isNotEmpty) {
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1&destination=${Uri.encodeComponent(task.partnerAddress)}');
    } else {
      return;
    }
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}



/// Small pill shown while customers' addresses are being placed on the map.
class _LocatingChip extends StatelessWidget {
  final MapProvider provider;
  final bool isDark;
  const _LocatingChip({required this.provider, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: MoboLoader(color: primaryColor),
          ),
          const SizedBox(width: 10),
          Text(
            'Locating addresses ${provider.locatingDone}/${provider.locatingTotal}',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
}


/// Small round "i" button at the map's corner; tapping it shows the
/// OpenStreetMap credit (instead of permanent text over the map).
class _MapCreditButton extends StatelessWidget {
  final bool isDark;
  const _MapCreditButton({required this.isDark});

  /// Shows the OpenStreetMap attribution dialog with a link to the copyright page.
  void _show(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Map data'),
        content: const Text('© OpenStreetMap contributors'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              launchUrl(
                Uri.parse('https://www.openstreetmap.org/copyright'),
                mode: LaunchMode.externalApplication,
              );
            },
            child: const Text('Copyright'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.65),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _show(context),
        child: SizedBox(
          width: 26,
          height: 26,
          child: Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
      ),
    );
  }
}
