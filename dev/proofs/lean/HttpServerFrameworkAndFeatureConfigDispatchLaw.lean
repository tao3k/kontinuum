/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Pure Gerbil-Stdlib HTTP Server Framework, POO Feature Dynamic-Config Pull,
  Native Status Preservation, Atomic ServerMux Non-Aliasing, and LIFO Drain-Before-Release
  Conservation (`dev/proofs/lean/HttpServerFrameworkAndFeatureConfigDispatchLaw.lean`).

  Zero `sorry`, zero `axiom`, zero `native_decide`, zero warnings under `-DwarningAsError=true`.
-/

namespace Kontinuum.HttpServerFrameworkAndFeatureConfigDispatchLaw

/-! ==========================================================================
    Section 1. Declarative HTTP Server Dynamic-Config Domain Admissibility
    ========================================================================== -/

/-- Declarative transport configuration owned by `Profiles.Config` (`http-server` domain)
    and pulled by the HTTP Server Framework via `Runtime.config` POO Features. -/
structure HttpServerConfig where
  listenPort       : Nat
  maxConnections   : Nat
  requestTimeoutS  : Nat
  responseTimeoutS : Nat
  maxBodyBytes     : Nat
  maxHeaderBytes   : Nat
  sseFlushBytes    : Nat
  drainTimeoutS    : Nat
  deriving DecidableEq, Repr

/-- Fail-closed admissibility predicate matching `validate-http-server-config-proto!`. -/
def httpServerConfigValid (c : HttpServerConfig) : Bool :=
  (c.listenPort ≤ 65535) &&
  (1 ≤ c.maxConnections && c.maxConnections ≤ 65536) &&
  (1 ≤ c.requestTimeoutS && c.requestTimeoutS ≤ 3600) &&
  (1 ≤ c.responseTimeoutS && c.responseTimeoutS ≤ 7200) &&
  (c.requestTimeoutS ≤ c.responseTimeoutS) &&
  (1024 ≤ c.maxBodyBytes && c.maxBodyBytes ≤ 268435456) &&
  (1024 ≤ c.maxHeaderBytes && c.maxHeaderBytes ≤ 1048576) &&
  (64 ≤ c.sseFlushBytes && c.sseFlushBytes ≤ 1048576) &&
  (1 ≤ c.drainTimeoutS && c.drainTimeoutS ≤ 300)

/-- Canonical default `HttpServerProfile.` values. -/
def defaultHttpServerConfig : HttpServerConfig :=
  { listenPort       := 19440
    maxConnections   := 512
    requestTimeoutS  := 60
    responseTimeoutS := 600
    maxBodyBytes     := 33554432
    maxHeaderBytes   := 16384
    sseFlushBytes    := 4096
    drainTimeoutS    := 15 }

/-- Tier-1 `host-http-start-bounds-valid?` requirement. -/
def hostHttpStartBoundsValid (maxConns reqToS respToS : Nat) : Bool :=
  (maxConns > 0) && (reqToS > 0) && (respToS > 0)

theorem default_http_server_config_valid :
    httpServerConfigValid defaultHttpServerConfig = true := by
  decide

theorem valid_http_server_config_implies_host_start_bounds (c : HttpServerConfig)
    (hv : httpServerConfigValid c = true) :
    hostHttpStartBoundsValid c.maxConnections c.requestTimeoutS c.responseTimeoutS = true := by
  simp only [httpServerConfigValid, hostHttpStartBoundsValid, Bool.and_eq_true,
    decide_eq_true_eq] at *
  omega

theorem valid_http_server_config_response_timeout_ge_request (c : HttpServerConfig)
    (hv : httpServerConfigValid c = true) :
    c.requestTimeoutS ≤ c.responseTimeoutS := by
  simp only [httpServerConfigValid, Bool.and_eq_true, decide_eq_true_eq] at hv
  omega

/-- Atomic Dynamic Config generation update: invalid candidates preserve prior config & gen. -/
def applyConfigReload (cur : HttpServerConfig) (curGen : Nat) (cand : HttpServerConfig) :
    HttpServerConfig × Nat :=
  if httpServerConfigValid cand then (cand, curGen + 1) else (cur, curGen)

theorem invalid_config_reload_preserves_state (cur cand : HttpServerConfig) (g : Nat)
    (hbad : httpServerConfigValid cand = false) :
    applyConfigReload cur g cand = (cur, g) := by
  simp [applyConfigReload, hbad]

theorem valid_config_reload_advances_gen_and_preserves_validity
    (cur cand : HttpServerConfig) (g : Nat)
    (hok : httpServerConfigValid cand = true) :
    (applyConfigReload cur g cand).2 = g + 1 ∧
    httpServerConfigValid (applyConfigReload cur g cand).1 = true := by
  simp [applyConfigReload, hok]

/-! ==========================================================================
    Section 2. Native Gerbil HTTP Status Code Total Preservation
    ========================================================================== -/

/-- Native Gerbil `:std/net/http/server` status-code resolver (`status-code->status` +
    RFC-9110 fallback): preserves every valid HTTP status code in `[100, 599]` and
    fails closed to `500` strictly outside `[100, 599]`. -/
def resolveHttpStatusCode (code : Nat) : Nat :=
  if 100 ≤ code ∧ code ≤ 599 then code else 500

theorem resolve_http_status_preserves_valid_code (code : Nat)
    (hlo : 100 ≤ code) (hhi : code ≤ 599) :
    resolveHttpStatusCode code = code := by
  simp [resolveHttpStatusCode, hlo, hhi]

theorem resolve_http_status_preserves_202_accepted :
    resolveHttpStatusCode 202 = 202 ∧ resolveHttpStatusCode 202 ≠ 500 := by
  decide

theorem resolve_http_status_preserves_rfc9110_extended_codes :
    resolveHttpStatusCode 200 = 200 ∧
    resolveHttpStatusCode 202 = 202 ∧
    resolveHttpStatusCode 408 = 408 ∧
    resolveHttpStatusCode 410 = 410 ∧
    resolveHttpStatusCode 413 = 413 ∧
    resolveHttpStatusCode 422 = 422 ∧
    resolveHttpStatusCode 429 = 429 ∧
    resolveHttpStatusCode 502 = 502 ∧
    resolveHttpStatusCode 503 = 503 := by
  decide

theorem resolve_http_status_fails_closed_out_of_range (code : Nat)
    (hout : code < 100 ∨ code > 599) :
    resolveHttpStatusCode code = 500 := by
  unfold resolveHttpStatusCode
  split
  · omega
  · rfl

/-! ==========================================================================
    Section 3. Domain-Blind Feature Route Mounting & Deterministic ServerMux
    ========================================================================== -/

inductive RouteMatchKind where
  | exact
  | prefixMatch
  deriving DecidableEq, Repr

/-- Declarative HTTP route descriptor contributed by a module's POO Feature.
    Uses abstract numeric IDs (`methodId`, `pathId`, `prefixLen`, `moduleId`) so
    the core framework invariants are completely domain- and model-blind. -/
structure RouteSpec where
  moduleId  : Nat
  methodId  : Nat
  pathId    : Nat
  kind      : RouteMatchKind
  prefixLen : Nat
  deriving DecidableEq, Repr

/-- Two routes conflict iff they share the same `(methodId, pathId, kind)`. -/
def routeConflicts (a b : RouteSpec) : Bool :=
  (a.methodId == b.methodId) && (a.pathId == b.pathId) && (a.kind == b.kind)

/-- A candidate route bundle is mount-admissible iff no route conflicts with any
    existing route owned by a different module. -/
def routeBundleAdmissible (existing : List RouteSpec) (modId : Nat) (incoming : List RouteSpec) : Bool :=
  incoming.all fun r =>
    (r.moduleId == modId) &&
    existing.all fun e => !(e.moduleId != modId && routeConflicts e r)

/-- Atomic mount: replaces any prior routes owned by `modId` when admissible;
    rejects conflicting mounts fail-closed without mutating `existing`. -/
def mountFeatureRoutes (existing : List RouteSpec) (modId : Nat) (incoming : List RouteSpec) :
    List RouteSpec × Bool :=
  if routeBundleAdmissible existing modId incoming then
    (existing.filter (fun r => r.moduleId != modId) ++ incoming, true)
  else
    (existing, false)

/-- Atomic unmount: removes strictly routes owned by `modId`, leaving all other
    modules' routes untouched (Mount Orthogonality). -/
def unmountFeatureRoutes (existing : List RouteSpec) (modId : Nat) : List RouteSpec :=
  existing.filter (fun r => r.moduleId != modId)

theorem rejected_mount_preserves_route_table (existing incoming : List RouteSpec) (modId : Nat)
    (hrej : routeBundleAdmissible existing modId incoming = false) :
    mountFeatureRoutes existing modId incoming = (existing, false) := by
  simp [mountFeatureRoutes, hrej]

theorem unmount_preserves_other_module_routes (existing : List RouteSpec) (modId otherId : Nat)
    (hne : otherId ≠ modId) (r : RouteSpec)
    (hmem : r ∈ existing) (hown : r.moduleId = otherId) :
    r ∈ unmountFeatureRoutes existing modId := by
  simp only [unmountFeatureRoutes, List.mem_filter, bne_iff_ne, ne_eq]
  exact ⟨hmem, by rw [hown]; exact hne⟩

theorem unmount_removes_all_target_module_routes (existing : List RouteSpec) (modId : Nat)
    (r : RouteSpec) (hmem : r ∈ unmountFeatureRoutes existing modId) :
    r.moduleId ≠ modId := by
  simp only [unmountFeatureRoutes, List.mem_filter, bne_iff_ne, ne_eq] at hmem
  exact hmem.2

/-- Deterministic dispatch precedence score:
    - Smuggling -> `0` (rejected fail-closed with 404 before lookup)
    - Exact match -> `2000000` (strictly beats every bounded prefix match)
    - Prefix match of length `L < 1000000` -> `1 + L` (longest prefix strictly wins)
    - No match -> `0` (404). -/
def routeDispatchPriority (smuggled : Bool) (matched : Bool) (kind : RouteMatchKind) (prefixLen : Nat) : Nat :=
  if smuggled || !matched then 0
  else
    match kind with
    | .exact       => 2000000
    | .prefixMatch => 1 + min prefixLen 999999

theorem smuggled_path_always_rejected (matched : Bool) (k : RouteMatchKind) (l : Nat) :
    routeDispatchPriority true matched k l = 0 := by
  simp [routeDispatchPriority]

theorem exact_route_strictly_beats_any_prefix (l : Nat) :
    routeDispatchPriority false true .exact 0 >
    routeDispatchPriority false true .prefixMatch l := by
  simp [routeDispatchPriority]
  omega

theorem longer_prefix_strictly_beats_shorter_prefix (lShort lLong : Nat)
    (hlt : lShort < lLong) (hcap : lLong ≤ 999999) :
    routeDispatchPriority false true .prefixMatch lLong >
    routeDispatchPriority false true .prefixMatch lShort := by
  simp [routeDispatchPriority]
  omega

/-! ==========================================================================
    Section 4. Drain-Before-Release LIFO Shutdown Conservation & Idempotency
    ========================================================================== -/

inductive ServerPhase where
  | init
  | running
  | draining
  | stopped
  deriving DecidableEq, Repr

structure FrameworkLifecycle where
  phase          : ServerPhase
  activeMounts   : List Nat   -- newest-mounted at head (LIFO stack)
  releasedOrder  : List Nat   -- order in which `on-release` hooks executed
  releaseCalls   : Nat
  deriving DecidableEq, Repr

/-- Request admission gate: requests are accepted strictly while `phase = .running`. -/
def frameworkAdmitRequest (st : FrameworkLifecycle) : Bool :=
  st.phase == .running

/-- Drain-before-release shutdown: transitions to `.stopped` FIRST, then runs every
    remaining mount's `on-release` hook in strict LIFO order (`activeMounts` head-to-tail),
    clearing `activeMounts`. Subsequent calls are strictly idempotent. -/
def frameworkStopAndRelease (st : FrameworkLifecycle) : FrameworkLifecycle :=
  match st.phase with
  | .stopped => st
  | _ =>
    { phase         := .stopped
      activeMounts  := []
      releasedOrder := st.releasedOrder ++ st.activeMounts
      releaseCalls  := st.releaseCalls + st.activeMounts.length }

theorem draining_and_stopped_reject_requests :
    frameworkAdmitRequest { phase := .draining, activeMounts := [], releasedOrder := [], releaseCalls := 0 } = false ∧
    frameworkAdmitRequest { phase := .stopped, activeMounts := [], releasedOrder := [], releaseCalls := 0 } = false := by
  decide

theorem stop_releases_all_mounts_once_in_lifo_order (st : FrameworkLifecycle)
    (hnot : st.phase ≠ .stopped) :
    let st' := frameworkStopAndRelease st
    st'.phase = .stopped ∧
    st'.activeMounts = [] ∧
    st'.releasedOrder = st.releasedOrder ++ st.activeMounts ∧
    st'.releaseCalls = st.releaseCalls + st.activeMounts.length := by
  cases hp : st.phase with
  | stopped => exact absurd hp hnot
  | init => simp [frameworkStopAndRelease, hp]
  | running => simp [frameworkStopAndRelease, hp]
  | draining => simp [frameworkStopAndRelease, hp]

theorem stop_is_strictly_idempotent (st : FrameworkLifecycle) :
    frameworkStopAndRelease (frameworkStopAndRelease st) = frameworkStopAndRelease st := by
  cases hp : st.phase <;> simp [frameworkStopAndRelease, hp]

theorem stop_post_state_never_admits_requests (st : FrameworkLifecycle) :
    frameworkAdmitRequest (frameworkStopAndRelease st) = false := by
  cases hp : st.phase <;> simp [frameworkStopAndRelease, frameworkAdmitRequest, hp]

end Kontinuum.HttpServerFrameworkAndFeatureConfigDispatchLaw
