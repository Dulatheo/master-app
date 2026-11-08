package kz.masterapp.android.features.reports

import kz.masterapp.core.*

/** The monthly report in feature terms. */
interface ReportsRepository {
    /** One month ("YYYY-MM"), or the master's current month when [month] is null. */
    suspend fun month(month: String?): ReportMonth
}

class ApiReportsRepository(private val api: Api) : ReportsRepository {
    override suspend fun month(month: String?): ReportMonth = api.report(month)
}
