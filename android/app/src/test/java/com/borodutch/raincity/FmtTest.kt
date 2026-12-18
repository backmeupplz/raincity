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
