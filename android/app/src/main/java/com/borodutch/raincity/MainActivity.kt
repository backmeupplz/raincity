package com.borodutch.raincity

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale

class MainActivity : ComponentActivity() {
    private val vm: AppModel by viewModels()
    private val ask = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { vm.startLocation() }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) deepLink(intent)
        setContent { App(vm, Actions(::enableLocation, ::share, ::feedback)) }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                vm.startLocation()
                launch { while (true) { vm.tick = nowS(); delay(10_000) } }
                try { while (true) { vm.refresh(); delay(20_000) } } finally { vm.stopLocation() }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        deepLink(intent)
    }

    /** https://raincitytransit.com/s/{id} */
    private fun deepLink(i: Intent?) {
        val seg = i?.data?.pathSegments ?: return
        if (seg.size == 2 && seg[0] == "s") vm.openStop(seg[1])
    }

    private fun enableLocation() = when {
        vm.loc == Loc.OFF -> startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
        !vm.systemAsked || shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_COARSE_LOCATION) -> {
            vm.markAsked()
            ask.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
        else -> startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
    }

    /** The mail app with the feedback email filled in; with none, the address and details go on the clipboard. */
    private fun feedback() {
        // The model, never the name the person gave the device.
        val m = Feedback.mail(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toString(), "Android ${Build.VERSION.RELEASE}",
            "${Build.MANUFACTURER} ${Build.MODEL}", Locale.getDefault().stripExtensions().toLanguageTag()) // no -u- regional preferences
        try {
            startActivity(Intent(Intent.ACTION_SENDTO, Uri.parse(m.url)).putExtra(Intent.EXTRA_SUBJECT, m.subject).putExtra(Intent.EXTRA_TEXT, m.body))
        } catch (_: ActivityNotFoundException) {
            getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Raincity Transit feedback", m.text))
            // In the app, not a system Toast: Android 13+ hides those behind its own clipboard preview.
            vm.toast = ToastMessage("No email app found, so the address and details are copied: paste them into an email.")
        }
    }

    private fun share(url: String) =
        startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url), null))
}
