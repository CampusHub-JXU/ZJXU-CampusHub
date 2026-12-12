package edu.zjxu.jxucampushub.platform.app_icon

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

class LauncherAliasIconsTest {
    @Test
    fun `launcher aliases retain their own adaptive icons after icon generation`() {
        val main = File("src/main")
        val android = "http://schemas.android.com/apk/res/android"
        val manifest = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }.newDocumentBuilder().parse(main.resolve("AndroidManifest.xml"))
        val aliases = manifest.getElementsByTagName("activity-alias")

        // Keep old component names for upgrades, including styles no longer offered in settings.
        val expected = mutableMapOf(
            "LauncherCeladon" to "ic_launcher",
            "LauncherCeladonDay" to "ic_launcher_celadon_day",
            "LauncherCrimson" to "ic_launcher_crimson",
            "LauncherRedBlack" to "ic_launcher_red_black",
        )
        for (i in 0..7) {
            expected["LauncherTheme$i"] = "ic_launcher_theme_$i"
            expected["LauncherTheme${i}Dark"] = "ic_launcher_theme_${i}_dark"
            expected["LauncherTheme${i}Auto"] = "ic_launcher_theme_${i}_auto"
        }

        assertEquals(expected.size, aliases.length)
        val icons = (0 until aliases.length).associate { index ->
            val alias = aliases.item(index) as Element
            alias.getAttributeNS(android, "name") to alias.getAttributeNS(android, "icon")
        }
        for ((alias, resource) in expected) {
            assertEquals(alias, "@mipmap/$resource", icons["edu.zjxu.jxucampushub.$alias"])
            val file = main.resolve("res/mipmap-anydpi-v26/$resource.xml")
            assertTrue("$alias requires $file", file.isFile)
        }
    }
}
