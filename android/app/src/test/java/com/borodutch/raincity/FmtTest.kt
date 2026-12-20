package com.borodutch.raincity

import org.junit.Assert.assertEquals
import org.junit.Test

class FmtTest {
    @Test fun text() {
        assertEquals("Burrard St @ Robson St", Fmt.place("Northbound Burrard St @ Robson St"))
        assertEquals("Howe St & W Georgia St", Fmt.near("Southbound Howe St @ W Georgia St"))
        assertEquals("Vancouver City Centre Station", Fmt.near("Vancouver City Centre Station"))
        assertEquals("144 m", Fmt.dist(144))
        assertEquals(listOf("Expo", "Millennium", "Canada", "WCE", "SeaBus", "99"),
            listOf("Expo Line", "Millennium Line", "Canada Line", "WCE", "SeaBus", "99").map(Fmt::badge))
    }

    @Test fun minutesUseServerClock() {
        // Device clock 10 min fast: the server's `now` still decides.
        val b = Api.board("""{"now":1000,"live":990,"lines":[{"route":"2","kind":"bus","headsign":"X","deps":[{"t":1170,"live":true}]}],"stops":[]}""", at = 1600)
        assertEquals(1000L, b.serverNow(1600))
        assertEquals(3, Fmt.minutes(b.lines[0].deps[0].t, b.serverNow(1600)))
        assertEquals(0, Fmt.minutes(1029, 1000))
        assertEquals(true, b.lines[0].deps[0].live)
    }
}

class FeedbackTest {
    @Test fun mail() {
        val m = Feedback.mail("1.0.3", "4", "Android 14", "Google Pixel 8", "en-CA")
        assertEquals("Raincity Transit feedback (Android 1.0.3)", m.subject)
        assertEquals("\n\n--\nApp: Raincity Transit Android 1.0.3 (4)\nSystem: Android 14\nDevice: Google Pixel 8\nLanguage: en-CA\n", m.body)
        assertEquals("mailto:support@borodutch.com?subject=Raincity%20Transit%20feedback%20%28Android%201.0.3%29" +
            "&body=%0D%0A%0D%0A--%0D%0AApp%3A%20Raincity%20Transit%20Android%201.0.3%20%284%29%0D%0ASystem%3A%20Android%2014" +
            "%0D%0ADevice%3A%20Google%20Pixel%208%0D%0ALanguage%3A%20en-CA%0D%0A", m.url)
        assertEquals("To: support@borodutch.com\nSubject: Raincity Transit feedback (Android 1.0.3)\n\n" +
            "App: Raincity Transit Android 1.0.3 (4)\nSystem: Android 14\nDevice: Google Pixel 8\nLanguage: en-CA\n", m.text)
    }
}
