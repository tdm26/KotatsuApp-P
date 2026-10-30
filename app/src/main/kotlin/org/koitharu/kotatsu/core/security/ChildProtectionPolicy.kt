package org.koitharu.kotatsu.core.security

object ChildProtectionPolicy {

	fun shouldHideAdultCards(isEnabled: Boolean, showCensoredAdultCards: Boolean): Boolean =
		isEnabled && !showCensoredAdultCards

	fun shouldShowCard(isEnabled: Boolean, isAdult: Boolean, showCensoredAdultCards: Boolean): Boolean =
		!isEnabled || !isAdult || showCensoredAdultCards

	fun shouldCensor(isEnabled: Boolean, isAdult: Boolean): Boolean =
		isEnabled && isAdult

	fun shouldBlockOpen(isEnabled: Boolean, isAdult: Boolean): Boolean =
		isEnabled && isAdult
}
