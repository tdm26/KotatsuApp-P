package org.koitharu.kotatsu.core.model

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AdultContentTagTest {

	@Test
	fun `recognizes explicit adult tag variants`() {
		listOf(
			"Adult",
			"Adults Only",
			"Mature Content",
			"Smut",
			"Hentai",
			"18+",
			"18 Plus",
			"NSFW",
			"R-18",
			"Pornhwa",
			"Non-Consensual",
		).forEach {
			assertTrue("Expected adult tag: $it", it.isAdultContentTag())
		}
	}

	@Test
	fun `does not classify ordinary genre tags as adult`() {
		listOf("Action", "Romance", "School Life", "Martial Arts", "Comedy").forEach {
			assertFalse("Expected safe tag: $it", it.isAdultContentTag())
		}
	}

	@Test
	fun `recognizes explicit title markers without matching ordinary titles`() {
		assertTrue("Example title [18+]".hasAdultContentMarker())
		assertTrue("Example title (Adult)".hasAdultContentMarker())
		assertTrue("Example title R-18".hasAdultContentMarker())
		assertTrue("Example title - NSFW".hasAdultContentMarker())
		assertTrue("Example title 18+".hasAdultContentMarker())
		assertFalse("Adulting is difficult".hasAdultContentMarker())
		assertFalse("Eighteen Again".hasAdultContentMarker())
		assertFalse("Uncensoredly honest".hasAdultContentMarker())
	}

	@Test
	fun `recognizes explicit adult language in multilingual descriptions`() {
		assertTrue("Se convierte en el juguete sexual de una princesa".hasAdultContentDescriptionMarker())
		assertTrue("Contains explicit nudity and intercourse".hasAdultContentDescriptionMarker())
		assertTrue("成人向けの性的な物語".hasAdultContentDescriptionMarker())
		assertFalse("A romantic comedy about school friends".hasAdultContentDescriptionMarker())
		assertFalse("The protagonist becomes an adult and starts a new job".hasAdultContentDescriptionMarker())
	}
}
