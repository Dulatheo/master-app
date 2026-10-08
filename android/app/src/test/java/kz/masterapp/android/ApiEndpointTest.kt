package kz.masterapp.android

import org.junit.Assert.assertEquals
import org.junit.Test

class ApiEndpointTest {
    @Test fun emulatorUsesHostLoopbackForLocalDevelopment() {
        for (host in listOf("MacBook-Pro-Dulat.local", "localhost", "127.0.0.1", "192.168.1.5", "172.16.1.2", "10.0.2.2")) {
            assertEquals("http://10.0.2.2:3000/v1", apiEndpoint("http://$host:3000/v1", true, true))
        }
        assertEquals("http://10.0.2.2:4321/v1", apiEndpoint("http://Mac.local:4321/v1", true, true))
    }
    @Test fun phoneReleaseAndRemoteServersKeepConfiguredAddress() {
        val local = "http://MacBook-Pro-Dulat.local:3000/v1"
        assertEquals(local, apiEndpoint(local, true, false))
        assertEquals(local, apiEndpoint(local, false, true))
        for (url in listOf("https://api.example.com/v1", "https://Mac.local:3000/v1", "http://example.com:3000/v1", "http://172.32.1.1:3000/v1")) {
            assertEquals(url, apiEndpoint(url, true, true))
        }
    }
}
