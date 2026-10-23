# Mobo Field Service — Design Palette

A complete reference for recreating the visual design of this app.

---

## 1. Colors

### Core Palette

| Name             | Hex / Flutter Value       | Usage                              |
|------------------|---------------------------|------------------------------------|
| Primary          | `#C03355`                 | Buttons, AppBar (dark), focus rings, active states |
| White / Secondary| `#FFFFFF`                 | Backgrounds, button foreground     |
| Scaffold BG Light| `#F9F9F9` (`Colors.grey[50]`) | Light mode page background      |
| Scaffold BG Dark | `#181A20`                 | Dark mode page background          |
| Background Fill  | `#F7F7F7`                 | Section backgrounds                |
| Input Fill       | `#F1F3F5`                 | Text field fill                    |
| Black Text       | `Colors.black87`          | Body text (light mode)             |

### Snackbar Colors

| Type    | Light BG    | Dark BG     |
|---------|-------------|-------------|
| Info    | `#4A5568`   | `#2D3748`   |
| Success | `#4A6B5A`   | `#2D4A3D`   |
| Warning | `#6B5A4A`   | `#4A3D2D`   |
| Error   | `#6B4A4A`   | `#4A2D2D`   |

### Status Badge Colors

| Status      | Color       |
|-------------|-------------|
| Draft       | Grey        |
| Waiting     | Orange      |
| Confirmed   | Orange      |
| Assigned    | Blue        |
| Done / Paid | Green       |
| Cancelled   | Red         |
| Sent / Posted | Blue      |
| Sale        | Green       |

### Shimmer / Skeleton Colors

| Mode  | Base Color  | Highlight   |
|-------|-------------|-------------|
| Light | `#F0F3F5`   | `#F7FAFC`   |
| Dark  | `#2A2A2A`   | `#3A3A3A`   |

### Connection Status Banner Colors

| Mode  | Background  | Text        |
|-------|-------------|-------------|
| Light | `#FFEEEA`   | `#B00020`   |
| Dark  | `#3B2C2C`   | `#FFB3B3`   |

### Other Semantic Colors

| Purpose              | Color                    |
|----------------------|--------------------------|
| Destructive actions  | `#D32F2F` (red)          |
| Error icon bg (light)| `Colors.red[50]`         |
| Error icon bg (dark) | `Colors.red[900]` @ 20%  |
| Input label (light)  | `#7F7F7F`                |
| Input text (light)   | `#000000`                |
| Filter chip unselected (light) | `#FCE4EC`      |
| Filter chip unselected (dark)  | `#2A2A2A`      |
| Group-by pill (light)| Black bg, white text     |

---

## 2. Typography

### Font Family
**Google Fonts — Manrope** (applied globally via `ThemeData`)

```dart
fontFamily: GoogleFonts.manrope().fontFamily,
```

### Text Style Scale

| Element              | Size | Weight        | Notes                         |
|----------------------|------|---------------|-------------------------------|
| Section card title   | 18   | `w600`        |                               |
| Dialog title         | 18   | `w700`        |                               |
| Dialog message       | 14   | default       | line-height `1.35`            |
| Dialog button        | —    | `w700`        |                               |
| Snackbar title       | 14   | `w600`        | White                         |
| Snackbar message     | 12   | —             |                               |
| Connection banner    | 12   | `w600`        |                               |
| Filter chip label    | 13   | `w500`        |                               |
| Pagination text      | 12   | `w600`        |                               |
| Input label          | —    | `w400`        | `#7F7F7F` (light)             |
| Input text           | —    | `w600`        |                               |
| Input hint           | 14   | default       | italic                        |
| Action tile title    | —    | `w600` if destructive |                       |
| Action tile subtitle | 13   | —             |                               |
| Group-by pill        | 12   | `w500`        |                               |
| Active filters badge | 12   | `w500`        |                               |
| Loading message      | 14   | —             |                               |
| Loading dialog text  | 14   | `w500`        |                               |
| Bottom nav labels    | 11   | —             | selected and unselected       |

---

## 3. Elevation & Shadows

### Card Shadow (dual-direction)
```dart
boxShadow: [
  BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 12, offset: Offset(4, 4)),
  BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 12, offset: Offset(-4, -4)),
]
```

### Section Card Shadow
```dart
BoxShadow(
  color: Colors.black.withOpacity(0.05),
  blurRadius: 16,
  spreadRadius: 2,
  offset: Offset(0, 6),
)
```

### Action Button Shadow
```dart
BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8, offset: Offset(0, 3))
```

### Snackbar Shadow
```dart
BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 8)
```

### Toggle Thumb Shadow
```dart
BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 4, offset: Offset(0, 2))
```

---

## 4. Border Radius

| Component              | Radius                        |
|------------------------|-------------------------------|
| Cards / Section Cards  | `12`                          |
| Buttons (ElevatedButton) | `12`                        |
| Input fields           | `12`                          |
| Dialogs                | `20`                          |
| Loading card           | `14`                          |
| Status badges          | `12`                          |
| Filter chips           | `8`                           |
| Shimmer skeleton boxes | `8`                           |
| Pagination pill        | `18`                          |
| Action button          | `10`                          |
| MoboCheckbox           | `6`                           |
| MoboToggle             | `16` (full pill)              |
| Active filters badge   | `5`                           |
| Snackbar               | `12`                          |

---

## 5. Spacing & Padding

### Common Paddings

| Component             | Padding                                      |
|-----------------------|----------------------------------------------|
| Card (widget)         | `horizontal: 20, vertical: 10`               |
| Card (margin)         | `horizontal: 18, vertical: 14`               |
| Section card header   | `all: 16`                                    |
| Dialog                | `all: 20`                                    |
| Empty state           | `all: 24`                                    |
| Loading widget card   | `horizontal: 24, vertical: 22`               |
| Connection status page| `all: 32`                                    |
| Action button         | `all: 15`                                    |
| Snackbar (floating)   | `left: 16, right: 16, bottom: 10`            |
| Snackbar content      | `all: 16`                                    |
| Filter chip           | `horizontal: 10, vertical: 8`               |
| Filter chip label     | `horizontal: 6`                              |
| Pagination pill       | `horizontal: 14, vertical: 7`               |
| Action tile content   | `horizontal: 16, vertical: 4`               |
| Status badge          | `horizontal: 12, vertical: 6`               |
| ElevatedButton        | `horizontal: 32, vertical: 14`              |

### Common Spacers (SizedBox)

| Usage                          | Height/Width |
|--------------------------------|--------------|
| Dialog sections                | `h: 16`      |
| Dialog button section padding  | `v: 12`      |
| Empty state title → message    | `h: 12`      |
| Empty state message → action   | `h: 6` → `h: 16` |
| Connection status sections     | `h: 24`, `h: 12` |
| Loading overlay message gap    | `h: 14`      |
| Shimmer item avatar gap        | `w: 16`      |
| Pagination prev/next gaps      | `w: 12`, `w: 6` |

---

## 6. Buttons

### ElevatedButton (Global Theme)
```dart
ElevatedButton.styleFrom(
  backgroundColor: Color(0xFFC03355),   // Primary
  foregroundColor: Colors.white,
  padding: EdgeInsets.symmetric(horizontal: 32, vertical: 14),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  elevation: 0,
)
```

### OutlinedButton (Empty State)
```dart
OutlinedButton(
  style: OutlinedButton.styleFrom(
    foregroundColor: theme.colorScheme.primary,
    side: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.4)),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  ),
)
```

### ActionButton (Full-Width Grey)
```dart
Container(
  padding: EdgeInsets.all(15),
  decoration: BoxDecoration(
    color: Colors.grey.shade400,
    borderRadius: BorderRadius.circular(10),
    border: Border.all(color: Colors.grey.shade300),
    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8, offset: Offset(0, 3))],
  ),
  child: Text(label, style: TextStyle(fontWeight: FontWeight.w600, color: Colors.white)),
)
```

---

## 7. Cards

### Standard Card
```dart
Container(
  margin: EdgeInsets.symmetric(horizontal: 18, vertical: 14),
  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 10),
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
      BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 12, offset: Offset(4, 4)),
      BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 12, offset: Offset(-4, -4)),
    ],
  ),
)
```

### Section Card
```dart
Container(
  decoration: BoxDecoration(
    color: Colors.white,  // or Colors.grey[900] in dark mode
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
      BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 16, spreadRadius: 2, offset: Offset(0, 6)),
    ],
  ),
  child: Column(children: [
    Padding(
      padding: EdgeInsets.all(16),
      child: Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
    ),
    // content...
  ]),
)
```

---

## 8. Input Fields

### Text Field
```dart
InputDecoration(
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: Color(0xFFC03355), width: 2),
  ),
  fillColor: Color(0xFFF1F3F5),
  filled: true,
  labelStyle: GoogleFonts.manrope(fontWeight: FontWeight.w400, color: Color(0xff7F7F7F)),
  hintStyle: GoogleFonts.manrope(fontSize: 14, fontStyle: FontStyle.italic),
)
```

---

## 9. Badges & Chips

### Status Badge
```dart
Container(
  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  decoration: BoxDecoration(
    color: statusColor.withOpacity(0.1),
    borderRadius: BorderRadius.circular(12),
    border: Border.all(color: statusColor.withOpacity(0.3), width: 1),
  ),
  child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: statusColor)),
)
```

### Filter Chip
```dart
FilterChip(
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  labelPadding: EdgeInsets.symmetric(horizontal: 6),
  selectedColor: Color(0xFFC03355),    // primary
  backgroundColor: Color(0xFFFCE4EC), // light mode unselected
  labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
  checkmarkColor: Colors.white,
)
```

---

## 10. Dialogs

### CommonDialog shell
```dart
Dialog(
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
  backgroundColor: Colors.white,  // Color(0xFF1E1E1E) in dark mode
  child: Padding(
    padding: EdgeInsets.all(20),
    child: Column(children: [
      // icon (optional)
      Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      SizedBox(height: 16),
      Text(message, style: TextStyle(fontSize: 14, height: 1.35)),
      SizedBox(height: 16),
      // buttons row
    ]),
  ),
)
```

---

## 11. Toggles & Checkboxes

### MoboToggle
```dart
// Track: 56×32, BorderRadius.circular(16)
// Thumb:  24×24, margin: EdgeInsets.all(3)
// Off  → transparent/light track, primary-colored thumb
// On   → primary track, white thumb
// Animation: 250ms
```

### MoboCheckbox
```dart
// Size: 22×22, BorderRadius.circular(6)
// Unchecked: 2px border, primary color
// Checked:   filled primary background, white tick
// Hover:     semi-transparent primary fill
// Animation: 150ms
```

---

## 12. Navigation

### Bottom Navigation Bar
```dart
// Library: flutter_snake_navigationbar
// Height: 64
// Elevation: 8
// Icon size: 26
// Label font size: 11 (selected & unselected)
// Selected item color: Primary (#C03355) light / White dark
// Shape: SnakeShape.indicator
// Tabs (in order): Dashboard, Task, Employee, Map, Timesheet
```

---

## 13. AppBar

### Light Mode
```dart
AppBarTheme(
  backgroundColor: Colors.grey[50],
  surfaceTintColor: Colors.grey[50],
  elevation: 0,
)
```

### Dark Mode
```dart
AppBarTheme(
  backgroundColor: Color(0xFFC03355),   // Primary
  foregroundColor: Colors.white,
  elevation: 0,
)
```

---

## 14. Loaders & Skeletons

### Loading Widget
- Animation variants: `staggeredDots`, `fourRotatingDots`
- Size: `40` (default), `20` (small)
- Overlay barrier: `Colors.black.withOpacity(0.2)`
- Card: `BorderRadius.circular(14)`, padding `horizontal: 24, vertical: 22`

### Shimmer Skeleton
```dart
// Duration: 1200ms
// Light: base #F0F3F5, highlight #F7FAFC
// Dark:  base #2A2A2A, highlight #3A3A3A
// Default line height: 14
// Default border radius: 8
```

---

## 15. Snackbar

```dart
SnackBar(
  behavior: SnackBarBehavior.floating,
  margin: EdgeInsets.only(left: 16, right: 16, bottom: 10),
  backgroundColor: typeColor,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  elevation: 8,
  content: Padding(
    padding: EdgeInsets.all(16),
    child: Row(children: [
      // icon in circle (EdgeInsets.all(6))
      // title (fontSize: 14, w600, white) + message (fontSize: 12)
    ]),
  ),
)
```

---

## 16. Theme Setup (Flutter boilerplate)

```dart
// pubspec.yaml dependencies needed:
// google_fonts
// flutter_snake_navigationbar
// loading_animation_widget (or similar)
// shimmer / custom shimmer
// lottie (for empty state animations)
// hugeicons (icon pack used for filter/search icons)
// provider (theme provider)
// shared_preferences (dark mode persistence)

MaterialApp(
  theme: AppTheme.lightTheme,
  darkTheme: AppTheme.darkTheme,
  themeMode: themeProvider.themeMode,
)
```

---

## Quick Reference Card

```
Primary:    #C03355  (rose-red)
BG Light:   #F9F9F9
BG Dark:    #181A20
Fill:       #F1F3F5
Font:       Manrope (Google Fonts)

Card radius:    12
Button radius:  12
Dialog radius:  20
Input radius:   12
Badge radius:   12

Card shadow:    black 5%, blur 12, offsets ±(4,4)
Button shadow:  none (elevation: 0)

Spacing unit:   8px base (most paddings are multiples of 4 or 8)
```
