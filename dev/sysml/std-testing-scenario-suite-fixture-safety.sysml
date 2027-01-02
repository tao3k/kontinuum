// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTestingScenarioSuiteFixtureSafety {
  requirement def ScenarioSuiteFixtureReq {
    doc /* Declarative S-expression/JSON scenario fixture loader with O(1)
         * 6-domain config LUT, fail-closed relative-path traversal guards,
         * atomic fault accounting, and eager POO sealing. */
  }
  part def ScenarioSuiteFixtureComponent {
    attribute sourcePath   = "std/testing/scenario-suite-fixture.ss";
    attribute quintSpec    = "dev/proofs/quint/std_testing_scenario_suite_fixture_safety_spec.qnt";
    attribute leanProof    = "dev/proofs/lean/AscentLineageAndSubFiveHundredFfiSafety.lean";
    attribute knownDomains = 6;
  }
}
