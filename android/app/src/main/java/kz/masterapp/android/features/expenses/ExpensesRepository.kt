package kz.masterapp.android.features.expenses

import kz.masterapp.core.*

/** "Расходы" in feature terms. Callers wrap saves in `RequestCoordinator.save`. */
interface ExpensesRepository {
    /** One month ("YYYY-MM"), or the master's current month when [month] is null. */
    suspend fun month(month: String?): ExpenseMonth
    /** Creates ([id] null) or edits an expense; editing a monthly one changes every month. */
    suspend fun save(id: String?, input: ExpenseInput)
    /** "Больше не повторять": the current month keeps its occurrence, later months get none. */
    suspend fun stop(id: String)
    suspend fun delete(id: String)
}

class ApiExpensesRepository(private val api: Api) : ExpensesRepository {
    override suspend fun month(month: String?): ExpenseMonth = api.expenses(month)
    override suspend fun save(id: String?, input: ExpenseInput) { api.saveExpense(id, input) }
    override suspend fun stop(id: String) { api.stopExpense(id) }
    override suspend fun delete(id: String) { api.deleteExpense(id) }
}
