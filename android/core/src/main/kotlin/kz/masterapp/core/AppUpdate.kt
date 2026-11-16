package kz.masterapp.core

import kotlinx.serialization.Serializable

@Serializable data class AppUpdateResponse(val update: AppUpdateOffer? = null)
@Serializable data class AppUpdateOffer(val mode: String, val targetVersion: String, val storeUrl: String, val texts: Map<String, AppUpdateCopy>)
@Serializable data class AppUpdateCopy(val title: String, val message: String, val update: String, val skip: String)
