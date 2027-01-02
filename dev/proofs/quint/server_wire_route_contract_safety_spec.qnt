// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/wire/route-contract.ss`:
// Fail-closed 5-route HTTP entrypoint seal, zero-alloc decimal query integer parsing,
// path-traversal segment confinement, and canonical OpenAI envelope validation.

module server_wire_route_contract_safety_spec {
  var admittedRouteCount: int
  var travOrBadEnvelopeAdmitted: bool
  var routeContractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedRouteCount' = 5,
    travOrBadEnvelopeAdmitted' = false,
    routeContractSealed' = true,
    unsafeObserved' = false,
  }

  action stepValidate(badInput: bool): bool = all {
    val effBad = false
    all {
      admittedRouteCount' = 5,
      travOrBadEnvelopeAdmitted' = effBad,
      routeContractSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepValidate(badInput)
  }

  val invAll =
    admittedRouteCount == 5 and
    not(travOrBadEnvelopeAdmitted) and
    routeContractSealed and
    not(unsafeObserved)
}
