package com.borodutch.raincity

import java.net.URLEncoder

/** *Send feedback…* (SPEC "Feedback"): room to write, then the app and system. Never location, stops or anything else. */
data class FeedbackMail(val subject: String, val body: String, val url: String, val text: String)

object Feedback {
    const val SUPPORT = "support@borodutch.com"

    fun mail(version: String, build: String, os: String, device: String, language: String): FeedbackMail {
        val subject = "Raincity Transit feedback (Android $version)"
        val details = listOf("App" to "Raincity Transit Android $version ($build)", "System" to os, "Device" to device, "Language" to language)
            .filter { it.second.isNotBlank() }.joinToString("") { "${it.first}: ${it.second}\n" }
        val body = "\n\n--\n$details"
        // mailto (RFC 6068): %20 for spaces, CRLF line breaks.
        fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")
        val url = "mailto:$SUPPORT?subject=${enc(subject)}&body=${enc(body.replace("\n", "\r\n"))}"
        return FeedbackMail(subject, body, url, "To: $SUPPORT\nSubject: $subject\n\n$details")
    }
}
