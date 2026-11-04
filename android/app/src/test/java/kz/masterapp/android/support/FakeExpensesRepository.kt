package kz.masterapp.android.support

import kz.masterapp.android.features.expenses.ExpensesRepository
import kz.masterapp.core.*

/** An in-memory expenses repository that records its calls and can fail; [months] answers each month read. */
class FakeExpensesRepository : ExpensesRepository {
    var today = "2026-11-04"
    val months = mutableMapOf<String, List<Expense>>()
    var fails: ApiFailure? = null
    /** Fails only month reads, as when a save went through and the refresh after it did not. */
    var readFails: ApiFailure? = null
    /** Runs once inside the next month read, before it answers: the master acting while the read is in flight. */
    var duringRead: (() -> Unit)? = null
    val calls = mutableListOf<String>()
    val inputs = mutableListOf<ExpenseInput>()

    private fun enter(call: String) {
        calls.add(call)
        fails?.let { throw it }
    }

    override suspend fun month(month: String?): ExpenseMonth {
        val key = month ?: today.take(7)
        enter("month:$key")
        duringRead?.let { duringRead = null; it() }
        readFails?.let { throw it }
        val items = months[key].orEmpty()
        val categories = items.groupBy { it.category }.map { (category, list) -> ExpenseCategoryTotal(category, list.sumOf { it.amountMinor }) }
            .sortedByDescending { it.totalMinor }
        return ExpenseMonth(key, today, items.sumOf { it.amountMinor }, categories, items)
    }

    override suspend fun save(id: String?, input: ExpenseInput) {
        enter("save:${id ?: "new"}")
        inputs.add(input)
    }

    override suspend fun stop(id: String) { enter("stop:$id") }

    override suspend fun delete(id: String) { enter("delete:$id") }
}
