package com.cybrosys.mobo_feild_service

import io.flutter.embedding.android.FlutterFragmentActivity

/// local_auth's Android implementation drives Android's BiometricPrompt,
/// which needs a FragmentManager to host its dialog fragment -- that only
/// exists on a FragmentActivity, not the plain FlutterActivity this file
/// used before ("... requires activity to be a FragmentActivity" is
/// local_auth's own check for exactly this, thrown the moment
/// authenticate() runs). FlutterFragmentActivity is Flutter's own
/// FragmentActivity subclass and is otherwise a drop-in replacement for
/// FlutterActivity.
class MainActivity : FlutterFragmentActivity()
