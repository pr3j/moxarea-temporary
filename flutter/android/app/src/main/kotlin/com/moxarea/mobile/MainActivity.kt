package com.moxarea.mobile

import io.flutter.embedding.android.FlutterFragmentActivity

// FragmentActivity (not plain FlutterActivity): local_auth biometric prompts
// require a FragmentActivity, otherwise authenticate() throws uiUnavailable
// and the user can never get past the lock screen on a real phone.
class MainActivity : FlutterFragmentActivity()
