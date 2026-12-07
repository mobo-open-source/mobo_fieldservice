# Mobo Field Service for Odoo

![Flutter](https://img.shields.io/badge/Flutter-%2302569B.svg?style=for-the-badge&logo=Flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white)
![Android](https://img.shields.io/badge/Android-3DDC84?style=for-the-badge&logo=android&logoColor=white)
![iOS](https://img.shields.io/badge/iOS-000000?style=for-the-badge&logo=ios&logoColor=white)
![Odoo](https://img.shields.io/badge/Odoo-Field%20Service-875A7B.svg?style=for-the-badge&logo=odoo&logoColor=white)
![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg?style=for-the-badge)

Mobo Field Service for Odoo is a mobile app that brings Odoo Field Service to Android and iOS. Built with Flutter, it lets technicians and field managers plan their day, reach the customer, track their time and close jobs on site — with every change read from and saved to your own Odoo database in real time.

##  Key Features

###  Dashboard
- **Today at a Glance**: Your tasks grouped as New, Nearby, In Progress and Planned.
- **Check In / Check Out**: Record attendance with one tap, with your location.
- **Task Overview**: Open, in-progress, done and overdue counts for your work.

###  Tasks & Visits
- **List and Kanban Views**: Browse tasks as a list or a board grouped by stage, with search, filters and group-by.
- **Task Details**: Customer, address, schedule, description, subtasks and status in one place.
- **Create and Edit Tasks**: Add tasks and subtasks and assign them to team members.
- **Products and Sale Orders**: Add products used on the job and open the related sale orders.
- **Worksheets, Signatures and Reports**: Fill in worksheets on site, capture the customer's signature and view the report.

###  Map & Navigation
- **Live Task Map**: See your tasks on a map and open them straight from a map card.
- **Routes and Directions**: In-app driving routes to the customer, or hand-off to your navigation app.

###  Time Tracking
- **Task Timer**: Start, pause, resume and save a timer on any task; a floating timer stays visible across the app.
- **Timesheets**: Add entries manually or by voice, then edit, delete and review your logged time.
- **Hours Summary**: Allocated, effective, total and remaining hours on every task.

###  Team & Shifts
- **Assignees**: View your team with each person's tasks and hours.
- **Shifts**: Plan and review shifts (Odoo 20 Planning).

###  Security & Access
- **Secure Authentication**: Session-based login with database selection and 2FA/TOTP support.
- **Biometric Security**: Quick, secure access via Fingerprint or Face ID.
- **Encrypted Storage**: Passwords and session ids stored via `flutter_secure_storage`.
- **Switch Account**: Toggle between different user accounts.
- **Multi-Company Support**: Work across the Odoo companies you have access to.

##  App Demo

<p align="center">
  <img src="assets/git/dashboard.png" width="18%" />
  <img src="assets/git/tasks.png" width="18%" />
  <img src="assets/git/task_details.png" width="18%" />
  <img src="assets/git/map.png" width="18%" />
  <img src="assets/git/timesheet.png" width="18%" />
</p>

*Visual preview of the dashboard, task board, task details with the running timer, task map with directions and voice timesheet entry.*

##  Technology Stack

- **Frontend**: Flutter (Dart)
- **State Management**: Provider
- **Backend Integration**: Odoo RPC (`odoo_rpc`) over JSON-RPC
- **Maps & Location**: `flutter_map` (OpenStreetMap), `geolocator`
- **Time Tracking**: `flutter_local_notifications` (running-timer notification), `speech_to_text`
- **Documents**: `pdfx`, `flutter_inappwebview`
- **Security**: `flutter_secure_storage`, `local_auth`

##  Platform Support

- **Android**: 7.0 (API level 24) and above
- **iOS**: 15.5 and above

### Permissions
The app may request:
- **Internet Access**: For Odoo server synchronization.
- **Location**: For check-in, nearby tasks and routes on the map (only while the app is in use).
- **Camera / Photos**: For task photos, profile images and barcode scanning.
- **Microphone / Speech Recognition**: For voice-to-text timesheet descriptions.
- **Notifications**: For the running-timer notification.
- **Biometrics**: For fingerprint / Face ID unlock.

##  Odoo Requirements

| Module | Required |
|---|---|
| Field Service (`industry_fsm`) | Yes |
| Planning (`planning_field_service`) | Odoo 20 only: Field Service runs through Planning |

Users need an internal (non-portal) Odoo account with Field Service access.

##  Project Structure

```
lib/
├── app/          # App entry, home scaffold and navigation
├── core/         # Odoo session and RPC layer, services, theme, constants
├── features/     # One folder per area: dashboard, tasks, map, timesheet,
│                 #   employee, shifts, login, profile, settings, company...
├── shared/       # Reusable widgets, dialogs, pickers and helpers
└── main.dart     # App entry point and provider setup
test/             # Unit and widget tests
```

##  Getting Started

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart SDK `>=3.9.2 <4.0.0`)
- Odoo Instance (Community or Enterprise) with Field Service installed
- Android Studio / VS Code

### Installation

1. **Clone the repository**
   ```bash
   git clone https://github.com/mobo-open-source/mobo_fieldservice.git
   cd mobo_fieldservice
   ```

2. **Install dependencies**
   ```bash
   flutter pub get
   ```

3. **Run the application**
   ```bash
   flutter run
   ```

### Release Signing (Android)

Release builds are signed with the key described in `android/key.properties`, which is **not** part of the repository. Create your own upload key and properties file:

```bash
keytool -genkeypair -v -keystore android/upload-keystore.jks -storetype PKCS12 \
  -alias upload -keyalg RSA -keysize 2048 -validity 10000
cp android/key.properties.example android/key.properties   # then fill in your passwords
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols
```

Without `key.properties` a release build stops with an error rather than signing with the public debug key; use a debug or profile build (`flutter run`, `flutter run --profile`) for local testing. Never commit `key.properties` or a keystore — both are git-ignored.

R8 shrinks and obfuscates the Android code in every release build. `--obfuscate --split-debug-info` does the same for the Dart code; keep the `build/symbols` folder of each published build to read its crash stack traces (`flutter symbolize`).

##  Configuration

1. **Server Setup**: Enter your Odoo Server URL and select a database on the login screen.
2. **Credentials**: Log in with your standard Odoo user credentials (2FA/TOTP supported).
3. **Company Selection**: Switch between allowed companies from the company selector.

### Map Services

Map tiles, address search and driving routes use the free public OpenStreetMap services by default. These allow light use only (see the [tile](https://operations.osmfoundation.org/policies/tiles/) and [Nominatim](https://operations.osmfoundation.org/policies/nominatim/) usage policies; `router.project-osrm.org` is a demo server). If you distribute a build to many users, point them at your own or a commercial provider at build time:

| Purpose | Default | Override |
|---|---|---|
| Map tiles | `tile.openstreetmap.org` | `--dart-define=MAP_TILE_URL=https://…/{z}/{x}/{y}.png` |
| Address search | `nominatim.openstreetmap.org` | `--dart-define=NOMINATIM_URL=https://…` |
| Driving routes (tried in order) | `router.project-osrm.org`, `routing.openstreetmap.de` | `--dart-define=ROUTING_URLS=https://…/route/v1/driving,…` |

The defaults live in `lib/core/const/map_endpoints.dart`.

### Plain HTTP Servers

Public servers must use `https://`. Plain `http://` is accepted only for servers on a local network or VPN, since many self-hosted Odoo servers there have no certificate: `localhost`, private and link-local IP addresses (`10.x`, `172.16–31.x`, `192.168.x`, `169.254.x`, `100.64.x`, IPv6 ULA / link-local), single-label host names and `.local`, `.lan`, `.home.arpa`, `.internal` names. The rule is enforced in the app (`lib/core/utils/server_url_policy.dart`) before anything is sent, and a saved session for a public `http://` server is signed out. On iOS, App Transport Security allows only local-network HTTP (`NSAllowsLocalNetworking`).

On an allowed `http://` server the password and all data still travel unencrypted, so the login screen shows a warning, and the password can't be entered until the user confirms they understand the connection is not secure (asked once per server). Use `https://` wherever possible.

##  Troubleshooting

- **Connection Error**: Ensure your server URL is correct (prefer `https://`) and Odoo is reachable from the device.
- **Login Issues**: Verify the database name and that the user is an internal user with Field Service access.
- **"Module Missing" on Login**: Install Field Service (`industry_fsm`, or `planning_field_service` on Odoo 20).
- **No Route on the Map**: The public routing servers may be busy or rate-limited; try again or configure your own (see Map Services).

##  Roadmap
- **Offline Mode**: Work on tasks without a connection and sync when back online.
- **Push Notifications**: Alerts for newly assigned tasks and schedule changes.
- **Attachment Support**: Richer document and photo handling on tasks.

##  License
See the [LICENSE](LICENSE) file for the main license and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) for details on included dependencies and their respective licenses.

##  Maintainers
**Team Mobo at Cybrosys Technologies**
- Email: [mobo@cybrosys.com](mailto:mobo@cybrosys.com)
- Website: [cybrosys.com](https://www.cybrosys.com)
