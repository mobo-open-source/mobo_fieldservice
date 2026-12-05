import '../../../core/services/geocoding_service.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/dashboard_task_model.dart';
import 'package:mobo_feild_service/core/const/map_endpoints.dart';

/// Loads the field service tasks shown on the dashboard task tabs and the map.
///
/// Tasks are read through [FsmGateway], enriched with their customer's address
/// and coordinates, and (for the nearby views) filtered by distance from the
/// device.
class DashboardTaskService {
  /// Maximum distance, in kilometres, for a task to count as "nearby".
  static const double _nearbyRadiusKm = 10.0;

  /// Odoo 17+: a task is finished by its state, not its stage -- "Mark as
  /// Done" leaves the stage where it was and Odoo shows the task as Done. So
  /// a done task leaves the New / In Progress / Planned tabs, is listed
  /// under Done and its badge says Done. Odoo 20 shifts have their own
  /// states (see FsmGateway) and Odoo 16 has no task state: stage, as before.
  static Future<bool> _byState() async =>
      !await FsmGateway.isPlanning() &&
      await OdooSessionManager.hasStateBasedClosing();

  /// `state`, read where the server has it (see [_byState]).
  static Future<List<String>> _stateField() async =>
      await _byState() ? const ['state'] : const [];

  /// Fetches the current user's tasks for the dashboard tab named [tab].
  ///
  /// Supported tabs are `New`, `In Progress`, `Planned`, `Done`, `Nearby` and
  /// `Assigned`; any other value behaves like `Assigned`. Tabs are matched on stage
  /// name, or on the task state for the Done tab and for hiding finished tasks from
  /// the working tabs when the server closes tasks by state. `Nearby` additionally
  /// filters by the device position. Errors are rethrown so callers can tell a
  /// failed request from an empty list.
  Future<List<DashboardTask>> fetchByTab(String tab) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];

    final userId = session.userId;
    final byState = await _byState();

    final base = <dynamic>[
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField(strict: true))
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
    ];

    List<dynamic> domain;
    if (tab == 'New') {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
        [
          'stage_id.name',
          'in',
          ['New', 'new'],
        ],
        // A finished task leaves the working tabs (see _byState).
        if (byState) OdooSessionManager.taskClosedLeaf(false),
      ];
    } else if (tab == 'In Progress') {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
        [
          'stage_id.name',
          'in',
          ['In Progress', 'In progress', 'in progress', 'Ongoing', 'ongoing'],
        ],
        // A finished task leaves the working tabs (see _byState).
        if (byState) OdooSessionManager.taskClosedLeaf(false),
      ];
    } else if (tab == 'Planned') {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
        [
          'stage_id.name',
          'in',
          ['Planned', 'planned', 'Plan', 'plan', 'Scheduled', 'scheduled'],
        ],
        // A finished task leaves the working tabs (see _byState).
        if (byState) OdooSessionManager.taskClosedLeaf(false),
      ];
    } else if (tab == 'Done') {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
        if (byState)
          ['state', '=', '1_done']
        else
          [
            'stage_id.name',
            'in',
            ['Done', 'done', 'Completed', 'completed', 'Complete', 'complete'],
          ],
      ];
    } else if (tab == 'Nearby') {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
        ['partner_id', '!=', false],
      ];
    } else if (tab == 'Assigned') {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
      ];
    } else {
      domain = [
        ...base,
        [
          'user_ids',
          'in',
          [userId],
        ],
      ];
    }

    try {
      final tasks = await FsmGateway.searchTasks(
        domain,
        fields: [
          'id',
          'name',
          'project_id',
          'stage_id',
          ...await _stateField(),
          'user_ids',
          'partner_id',
          'date_deadline',
          'planned_date_begin',
          'priority',
        ],
        order: 'name asc',
      );

      // Collect unique partner IDs
      final partnerIds = tasks
          .map((t) => t['partner_id'])
          .where((v) => v is List && v.isNotEmpty)
          .map((v) => (v as List)[0] as int)
          .toSet()
          .toList();

      // Fetch partner address + lat/lon fields
      final Map<int, Map<String, dynamic>> partnerMap = {};
      if (partnerIds.isNotEmpty) {
        final partners = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', partnerIds],
            ],
          ],
          'kwargs': {
            'fields': [
              'id',
              'street',
              'city',
              'country_id',
              'country_code',
              'zip',
              'state_id',
              'partner_latitude',
              'partner_longitude',
            ],
          },
        });

        if (partners is List) {
          for (final p in partners.whereType<Map<String, dynamic>>()) {
            final id = (p['id'] as num).toInt();
            final countryRaw = p['country_id'];
            partnerMap[id] = {
              'street': p['street'] is String ? p['street'] : '',
              'city': p['city'] is String ? p['city'] : '',
              'country': countryRaw is List && countryRaw.length >= 2
                  ? countryRaw[1].toString()
                  : '',
              'zip': p['zip'] is String ? p['zip'] : '',
              'country_code': p['country_code'] is String
                  ? p['country_code']
                  : '',
              'state': p['state_id'] is List && (p['state_id'] as List).length >= 2
                  ? (p['state_id'] as List)[1].toString()
                  : '',
              'lat': (p['partner_latitude'] as num?)?.toDouble() ?? 0.0,
              'lng': (p['partner_longitude'] as num?)?.toDouble() ?? 0.0,
            };
          }
        }
      }

      // Inject address fields
      var parsed = tasks.map((t) {
        final partnerRaw = t['partner_id'];
        if (partnerRaw is List && partnerRaw.isNotEmpty) {
          final pid = (partnerRaw[0] as num).toInt();
          final addr = partnerMap[pid];
          if (addr != null) {
            t['partner_street'] = addr['street'];
            t['partner_zip'] = addr['zip'];
            t['partner_state'] = addr['state'];
            t['partner_city'] = addr['city'];
            t['partner_country'] = addr['country'];
            t['partner_country_code'] = addr['country_code'];
            t['partner_lat'] = addr['lat'];
            t['partner_lng'] = addr['lng'];
          }
        }
        return DashboardTask.fromMap(t);
      }).toList();

      // For Nearby tab: get device location and filter within radius
      if (tab == 'Nearby') {
        parsed = await _filterNearby(parsed);
      }

      return parsed;
    } catch (_) {
      // Propagate instead of returning []: a failed request used to look
      // exactly like "no tasks", got cached as an empty list for the tab
      // (see DashboardTaskProvider._cache) and stayed that way, and a
      // background refresh would have blanked a list already on screen.
      // The provider decides what to show.
      rethrow;
    }
  }

  /// Same as fetchByTab('Nearby') but accepts an already-fetched [pos]
  /// so GPS is not requested a second time.
  Future<List<DashboardTask>> fetchNearbyWithPosition(Position pos) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];

    final base = <dynamic>[
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField())
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
      ['partner_id', '!=', false],
    ];

    try {
      final tasks = await FsmGateway.searchTasks(
        base,
        fields: [
          'id',
          'name',
          'project_id',
          'stage_id',
          ...await _stateField(),
          'user_ids',
          'partner_id',
          'date_deadline',
          'planned_date_begin',
          'priority',
        ],
        order: 'name asc',
      );

      final partnerIds = tasks
          .map((t) => t['partner_id'])
          .where((v) => v is List && v.isNotEmpty)
          .map((v) => (v as List)[0] as int)
          .toSet()
          .toList();

      final Map<int, Map<String, dynamic>> partnerMap = {};
      if (partnerIds.isNotEmpty) {
        final partners = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', partnerIds],
            ],
          ],
          'kwargs': {
            'fields': [
              'id',
              'street',
              'city',
              'country_id',
              'country_code',
              'zip',
              'state_id',
              'partner_latitude',
              'partner_longitude',
            ],
          },
        });
        if (partners is List) {
          for (final p in partners.whereType<Map<String, dynamic>>()) {
            final id = (p['id'] as num).toInt();
            final countryRaw = p['country_id'];
            partnerMap[id] = {
              'street': p['street'] is String ? p['street'] : '',
              'city': p['city'] is String ? p['city'] : '',
              'country': countryRaw is List && countryRaw.length >= 2
                  ? countryRaw[1].toString()
                  : '',
              'zip': p['zip'] is String ? p['zip'] : '',
              'country_code': p['country_code'] is String
                  ? p['country_code']
                  : '',
              'state': p['state_id'] is List && (p['state_id'] as List).length >= 2
                  ? (p['state_id'] as List)[1].toString()
                  : '',
              'lat': (p['partner_latitude'] as num?)?.toDouble() ?? 0.0,
              'lng': (p['partner_longitude'] as num?)?.toDouble() ?? 0.0,
            };
          }
        }
      }

      var parsed = tasks.map((t) {
        final partnerRaw = t['partner_id'];
        if (partnerRaw is List && partnerRaw.isNotEmpty) {
          final pid = (partnerRaw[0] as num).toInt();
          final addr = partnerMap[pid];
          if (addr != null) {
            t['partner_street'] = addr['street'];
            t['partner_zip'] = addr['zip'];
            t['partner_state'] = addr['state'];
            t['partner_city'] = addr['city'];
            t['partner_country'] = addr['country'];
            t['partner_country_code'] = addr['country_code'];
            t['partner_lat'] = addr['lat'];
            t['partner_lng'] = addr['lng'];
          }
        }
        return DashboardTask.fromMap(t);
      }).toList();

      // Filter using the provided position — no extra GPS call
      parsed = await _filterNearbyWithPos(parsed, pos);
      return parsed;
    } catch (e) {
      return [];
    }
  }

  /// Every task assigned to the current user, with its customer's address
  /// and any coordinates stored on the partner -- but NOT geocoded yet, so
  /// the map can show the located ones immediately and place the rest as
  /// they're resolved (see [locateTask]).
  Future<List<DashboardTask>> fetchMyTasksUnresolved() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];
    final userId = session.userId;

    final base = <dynamic>[
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField())
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
      ['partner_id', '!=', false],
      [
        'user_ids',
        'in',
        [userId],
      ],
    ];

    try {
      final tasks = await FsmGateway.searchTasks(
        base,
        fields: [
          'id',
          'name',
          'project_id',
          'stage_id',
          ...await _stateField(),
          'user_ids',
          'partner_id',
          'date_deadline',
          'planned_date_begin',
          'priority',
        ],
        order: 'name asc',
      );

      final partnerIds = tasks
          .map((t) => t['partner_id'])
          .where((v) => v is List && v.isNotEmpty)
          .map((v) => (v as List)[0] as int)
          .toSet()
          .toList();

      final Map<int, Map<String, dynamic>> partnerMap = {};
      if (partnerIds.isNotEmpty) {
        final partners = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', partnerIds],
            ],
          ],
          'kwargs': {
            'fields': [
              'id',
              'street',
              'city',
              'country_id',
              'country_code',
              'zip',
              'state_id',
              'partner_latitude',
              'partner_longitude',
            ],
          },
        });
        if (partners is List) {
          for (final p in partners.whereType<Map<String, dynamic>>()) {
            final id = (p['id'] as num).toInt();
            final countryRaw = p['country_id'];
            partnerMap[id] = {
              'street': p['street'] is String ? p['street'] : '',
              'city': p['city'] is String ? p['city'] : '',
              'country': countryRaw is List && countryRaw.length >= 2
                  ? countryRaw[1].toString()
                  : '',
              'zip': p['zip'] is String ? p['zip'] : '',
              'country_code': p['country_code'] is String
                  ? p['country_code']
                  : '',
              'state': p['state_id'] is List && (p['state_id'] as List).length >= 2
                  ? (p['state_id'] as List)[1].toString()
                  : '',
              'lat': (p['partner_latitude'] as num?)?.toDouble() ?? 0.0,
              'lng': (p['partner_longitude'] as num?)?.toDouble() ?? 0.0,
            };
          }
        }
      }

      var parsed = tasks.map((t) {
        final partnerRaw = t['partner_id'];
        if (partnerRaw is List && partnerRaw.isNotEmpty) {
          final pid = (partnerRaw[0] as num).toInt();
          final addr = partnerMap[pid];
          if (addr != null) {
            t['partner_street'] = addr['street'];
            t['partner_zip'] = addr['zip'];
            t['partner_state'] = addr['state'];
            t['partner_city'] = addr['city'];
            t['partner_country'] = addr['country'];
            t['partner_country_code'] = addr['country_code'];
            t['partner_lat'] = addr['lat'];
            t['partner_lng'] = addr['lng'];
          }
        }
        return DashboardTask.fromMap(t);
      }).toList();

      return parsed;
    } catch (_) {
      // See [fetchByTab]: a failed read must not pass for "no tasks". Its
      // callers ([MapProvider.load], [fetchMyTasksWithPosition]) already
      // handle an exception.
      rethrow;
    }
  }

  /// True when the task already has usable coordinates.
  static bool hasCoords(DashboardTask t) =>
      t.partnerLat.isFinite &&
      t.partnerLng.isFinite &&
      !(t.partnerLat == 0.0 && t.partnerLng == 0.0);

  /// The task with its position filled in (stored coordinates win, then the
  /// geocoder), or null when it can't be placed reliably.
  Future<DashboardTask?> locateTask(DashboardTask task) async {
    if (hasCoords(task)) return task;
    if (task.partnerAddress.trim().isEmpty) return null;
    final geo = await _geocode(task);
    if (geo == null) return null;
    return task.withCoords(
      geo.lat,
      geo.lng,
      approximate: geo.precision == GeoPrecision.area,
    );
  }

  /// Same as fetchByTab('Assigned') but accepts an already-fetched [pos]
  Future<List<DashboardTask>> fetchMyTasksWithPosition(Position pos) async {
    try {
      final parsed = await fetchMyTasksUnresolved();
      final resolvedTasks = <DashboardTask>[];
      for (final task in parsed) {
        double lat = task.partnerLat;
        double lng = task.partnerLng;
        var approximate = false;

        if (lat == 0.0 && lng == 0.0) {
          if (task.partnerAddress.trim().isEmpty) {
            continue;
          }
          final geo = await _geocode(task);
          if (geo == null) {
            continue;
          }
          lat = geo.lat;
          lng = geo.lng;
          approximate = geo.precision == GeoPrecision.area;
        }
        resolvedTasks.add(task.withCoords(lat, lng, approximate: approximate));
      }

      return resolvedTasks;
    } catch (e) {
      return [];
    }
  }

  /// Keeps the tasks within [_nearbyRadiusKm] of [pos].
  ///
  /// Tasks without stored coordinates are geocoded from their address; those that
  /// cannot be placed are dropped. The returned tasks carry their resolved
  /// coordinates so the map can pin them.
  Future<List<DashboardTask>> _filterNearbyWithPos(
    List<DashboardTask> tasks,
    Position pos,
  ) async {
    final nearby = <DashboardTask>[];

    for (final task in tasks) {
      double lat = task.partnerLat;
      double lng = task.partnerLng;
      var approximate = false;

      if (lat == 0.0 && lng == 0.0) {
        if (task.partnerAddress.trim().isEmpty) {
          continue;
        }
        final geo = await _geocode(task);
        if (geo == null) {
          continue;
        }
        lat = geo.lat;
        lng = geo.lng;
        approximate = geo.precision == GeoPrecision.area;
      }

      final distKm = _haversineKm(pos.latitude, pos.longitude, lat, lng);
      final within = distKm <= _nearbyRadiusKm;

      // Always store resolved coords so the map can pin the task
      if (within) nearby.add(task.withCoords(lat, lng, approximate: approximate));
    }

    return nearby;
  }

  /// Keeps the tasks within [_nearbyRadiusKm] of the device's current position.
  ///
  /// Requests location permission when needed and returns an empty list when
  /// location is unavailable or denied. Tasks without stored coordinates are
  /// geocoded from their address. Also issues a reverse-geocoding request whose
  /// result is currently unused.
  Future<List<DashboardTask>> _filterNearby(List<DashboardTask> tasks) async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return [];

      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return [];
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      // Reverse geocode to get human-readable location name
      try {
        final uri = Uri.parse(
          '${MapEndpoints.nominatimBaseUrl}/reverse?lat=${pos.latitude}&lon=${pos.longitude}&format=json',
        );
        final resp = await http
            .get(uri, headers: {'User-Agent': 'MoboFieldService/1.0'})
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final address = data['address'] as Map<String, dynamic>?;
          final name = [
            address?['road'],
            address?['suburb'] ?? address?['neighbourhood'],
            address?['city'] ?? address?['town'] ?? address?['village'],
            address?['state'],
            address?['country'],
          ].whereType<String>().join(', ');
        }
      } catch (_) {}

      final nearby = <DashboardTask>[];

      for (final task in tasks) {
        double lat = task.partnerLat;
        double lng = task.partnerLng;

        // No stored coords — geocode the address string
        if (lat == 0.0 && lng == 0.0) {
          if (task.partnerAddress.trim().isEmpty) {
            continue;
          }
          final geo = await _geocode(task);
          if (geo == null) {
            continue;
          }
          lat = geo.lat;
          lng = geo.lng;
        }

        final distKm = _haversineKm(pos.latitude, pos.longitude, lat, lng);
        final within = distKm <= _nearbyRadiusKm;
        if (within) nearby.add(task);
      }

      return nearby;
    } catch (e) {
      return [];
    }
  }

  /// Places a task on the map from its customer's address (see
  /// [GeocodingService]: structured search restricted to the customer's
  /// country, graded accuracy, remembered). An address with no street,
  /// town, state or postcode (a country alone) isn't searched: it would
  /// only ever give a wrong pin.
  Future<GeoPoint?> _geocode(DashboardTask task) =>
      GeocodingService.instance.locate(task.addressParts);

  /// Haversine formula — returns distance in kilometres.
  double _haversineKm(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0;
    final dLat = _rad(lat2 - lat1);
    final dLon = _rad(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  /// Converts [deg] degrees to radians.
  double _rad(double deg) => deg * math.pi / 180;
}
