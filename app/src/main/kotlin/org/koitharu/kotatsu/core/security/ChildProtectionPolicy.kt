package org.koitharu.kotatsu.core.security

object ChildProtectionPolicy {

	fun shouldHideAdultFromFeed(isEnabled: Boolean, showCensoredAdultCards: Boolean): Boolean =
		isEnabled && !showCensoredAdultCards

	fun shouldCensor(isEnabled: Boolean, isAdult: Boolean): Boolean =
		isEnabled && isAdult

	fun shouldBlockOpen(isEnabled: Boolean, isAdult: Boolean): Boolean =
		isEnabled && isAdult
}
