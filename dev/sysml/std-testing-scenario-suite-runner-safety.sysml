// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTestingScenarioSuiteRunnerSafety {
  requirement def ScenarioSuiteRunnerReq {
    doc /* Zero-FFI declarative scenario suite runner with closed 2-method HTTP LUT,
         * bounded host/port/status parsers, 16-kind pure assertion evaluator,
         * zero hardcoded model names, and eager POO engine sealing. */
  }
  part def ScenarioSuiteRunnerComponent {
    attribute sourcePath      = "std/testing/scenario-suite-runner.ss";
    attribute quintSpec       = "dev/proofs/quint/std_testing_scenario_suite_runner_safety_spec.qnt";
    attribute leanProof       = "dev/proofs/lean/ChatContextAndPrefillSafety.lean";
    attribute admittedMethods = 2;
  }
}
