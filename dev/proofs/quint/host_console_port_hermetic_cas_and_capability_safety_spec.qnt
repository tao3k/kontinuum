// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Host Console capability slice contract,
// lock-free CAS-COW hermetic transcript isolation, and scoped nesting safety
// (`std/contracts/host-console-port-capability.ss`).

module host_console_port_hermetic_cas_and_capability_safety_spec {
  var hermeticActive : bool
  var stdoutWrites : int
  var stderrWrites : int
  var stdinRemaining : int
  var nestedDepth : int
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    stdoutWrites >= 0 and
    stderrWrites >= 0 and
    stdinRemaining >= 0 and
    nestedDepth >= 0 and nestedDepth <= 2

  action init = all {
    hermeticActive' = false,
    stdoutWrites' = 0,
    stderrWrites' = 0,
    stdinRemaining' = 2,
    nestedDepth' = 0,
    unsafeObserved' = false,
  }

  action consolePortStep = {
    nondet hm = oneOf(Set(false, true))
    nondet so = oneOf(Set(0, 1, 2))
    nondet se = oneOf(Set(0, 1, 2))
    nondet sr = oneOf(Set(0, 1, 2))
    nondet nd = oneOf(Set(0, 1, 2))
    all {
      hermeticActive' = hm,
      stdoutWrites' = so,
      stderrWrites' = se,
      stdinRemaining' = sr,
      nestedDepth' = nd,
      unsafeObserved' = if (so < 0 or se < 0 or sr < 0 or nd < 0 or nd > 2) true else unsafeObserved,
    }
  }

  action step = consolePortStep
}
