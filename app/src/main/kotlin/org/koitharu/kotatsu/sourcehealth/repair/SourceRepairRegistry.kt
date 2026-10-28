package org.koitharu.kotatsu.sourcehealth.repair

import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class SourceRepairRegistry private constructor(
	private val recipes: List<SourceRepairRecipe>,
) {

	@Inject
	constructor(boundedRetry: BoundedRetryRepairRecipe) : this(listOf(boundedRetry))

	internal constructor(vararg recipes: SourceRepairRecipe) : this(recipes.toList())

	fun find(id: String): SourceRepairRecipe? = recipes.find { it.metadata.id == id }

	fun matching(context: SourceRepairContext): List<SourceRepairRecipe> = recipes.filter { it.supports(context) }

	fun registeredRecipes(): List<SourceRepairRecipeMetadata> = recipes.map(SourceRepairRecipe::metadata)
}
