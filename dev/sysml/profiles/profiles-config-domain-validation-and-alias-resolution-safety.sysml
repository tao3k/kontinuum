// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesConfigDomainValidationAndAliasResolutionSafety {
  requirement def R_ConfigDomainBudgetAndAliasSafety {
    doc /* profiles/config/objects.ss must enforce think-min-budget <= thinking-max-tokens
           when thinking is enabled, reject negative jitter and non-finite slice-ms,
           eagerly force POO domain prototypes, and detect cyclic alias chains. */
  }
  part def ProfilesConfigInterfaceRepository {
    attribute modulePath = "profiles/config/objects.ss";
    attribute proofFile = "dev/proofs/lean/Tier3DiskCustodyFailover.lean";
    attribute quintSpec = "dev/proofs/quint/profiles_config_domain_validation_and_alias_resolution_safety_spec.qnt";
  }
}
