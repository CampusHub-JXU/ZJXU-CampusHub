package edu.zjxu.jxucampushub.platform.auth

/**
 * Package-level whitelist for the shared auth provider. The `knownSigner`
 * permission already restricts callers to the pinned debug certificate; this
 * policy additionally refuses unrelated debug apps signed with that same
 * local debug certificate.
 */
object SharedAuthCallerPolicy {
    const val OWNER_PACKAGE = "edu.zjxu.jxucampushub"
    const val DEBUG_PACKAGE = "edu.zjxu.jxucampushub.dev"

    fun allows(ownerPackage: String, callingPackages: List<String>?): Boolean {
        if (callingPackages.isNullOrEmpty()) return false
        if (callingPackages.contains(ownerPackage)) return true
        return ownerPackage == OWNER_PACKAGE && callingPackages.contains(DEBUG_PACKAGE)
    }
}
