;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Dev Startup `.o1` Fan-Out, Accept-Loop Fault
;;; Liveness, Machine Catalog-ID Symbol, and `UM-1f` Zero-Ghost-Wait Policy
;;; (`std/algorithms/serve-startup-budget-policy.ss`).
;;;
;;; Formally proved in:
;;;   - `dev/proofs/lean/ServeDevStartupAndAcceptLivenessSafety.lean`
;;;   - `dev/proofs/quint/serve_dev_startup_and_accept_liveness_spec.qnt`
;;; Bound via `leanpoo-verify` ITF conformance & blocking source mutations.
;;; Strictly zero C/FFI, zero heavy imports, zero raw mutexes, zero mutable globals.

(export
  +sd-verdict-admit+
  +sd-verdict-reject-o1-budget+
  +sd-verdict-reject-silent-hang+
  +sd-verdict-reject-catalog-id+
  +sd-verdict-reject-ghost-wait+
  +sd-o1-cap-coord-serve+
  +sd-o1-cap-worker-main+
  +sd-o1-cap-route-dispatch+
  +sd-o1-cap-coord-cli+
  +sd-o1-cap-worker-full-rt+
  serve-startup-o1-budget-admissible?
  serve-accept-loop-fault-contained?
  machine-catalog-id-canonical-symbol
  machine-catalog-id-valid?
  uma-zero-ghost-wait-should-reject-now?
  uma-zero-ghost-wait-admissible?
  serve-startup-contract-verdict)

(def +sd-verdict-admit+              'admit)
(def +sd-verdict-reject-o1-budget+   'reject-o1-budget)
(def +sd-verdict-reject-silent-hang+ 'reject-silent-hang)
(def +sd-verdict-reject-catalog-id+  'reject-catalog-id)
(def +sd-verdict-reject-ghost-wait+  'reject-ghost-wait)

;; Strict macOS `dyld4` O(N^2 log N) `.o1` fan-out ceilings (anti-regression hard bounds).
(def +sd-o1-cap-coord-serve+    450)
(def +sd-o1-cap-worker-main+    650)
(def +sd-o1-cap-route-dispatch+ 750)
(def +sd-o1-cap-coord-cli+      1250)
(def +sd-o1-cap-worker-full-rt+ 1500)

;; Law S-1: Startup `.o1` fan-out, forbidden-import isolation & boot-time ceiling.
;;   role in {'coordinator-serve, 'worker-main, 'route-dispatch, 'coordinator-cli, 'worker-full-rt}
(def (serve-startup-o1-budget-admissible?
       (role : :symbol)
       (o1-count : :fixnum)
       (mtl-count : :fixnum)
       (prs-count : :fixnum)
       (tp-count : :fixnum)
       (asc-count : :fixnum)
       (boot-ms : :fixnum)) => :boolean
  (and (fx>= o1-count 0) (fx>= mtl-count 0) (fx>= prs-count 0)
       (fx>= tp-count 0) (fx>= asc-count 0) (fx>= boot-ms 0)
       (cond
         ((eq? role 'coordinator-serve)
          (and (fx<= o1-count +sd-o1-cap-coord-serve+)
               (fx= mtl-count 0) (fx= prs-count 0) (fx= tp-count 0) (fx= asc-count 0)
               (fx<= boot-ms 2500)))
         ((eq? role 'worker-main)
          (and (fx<= o1-count +sd-o1-cap-worker-main+)
               (fx= mtl-count 0) (fx= prs-count 0) (fx= tp-count 0) (fx= asc-count 0)
               (fx<= boot-ms 2500)))
         ((eq? role 'route-dispatch)
          (and (fx<= o1-count +sd-o1-cap-route-dispatch+)
               (fx= mtl-count 0) (fx= asc-count 0)
               (fx<= boot-ms 4000)))
         ((eq? role 'coordinator-cli)
          (and (fx<= o1-count +sd-o1-cap-coord-cli+)
               (fx= mtl-count 0) (fx= prs-count 0) (fx= tp-count 0) (fx= asc-count 0)
               (fx<= boot-ms 15000)))
         ((eq? role 'worker-full-rt)
          (and (fx<= o1-count +sd-o1-cap-worker-full-rt+)
               (fx= prs-count 0) (fx= asc-count 0)
               (fx<= boot-ms 15000)))
         (else #f))))

;; Law S-2: Accept-Loop Fault Containment & Zero-Silent-Hang Liveness.
;; While a listening socket remains open (`listen-open? = #t`), any per-connection
;; dispatch/preload fault MUST be caught, replied to explicitly (`error-replied? = #t`),
;; and MUST keep the accept loop alive (`loop-alive? = #t`). A dead accept loop with
;; an open listener socket (`listen-open? ∧ ¬loop-alive?`) is strictly forbidden.
(def (serve-accept-loop-fault-contained?
       (listen-open? : :boolean)
       (fault-occurred? : :boolean)
       (fault-caught? : :boolean)
       (error-replied? : :boolean)
       (loop-alive? : :boolean)) => :boolean
  (cond
    ((not listen-open?) #t)
    ((not loop-alive?) #f)
    ((not fault-occurred?) #t)
    (else (and fault-caught? error-replied?))))

;; Law S-3: Machine Tile Catalog-ID Non-Empty Symbol Contract.
;; Converts `(platform-id, rev)` into a canonical non-empty symbol `platform:rev`,
;; eliminating pair/list catalog-ID crashes (`(macos-apple-pro 0)`).
(def (machine-catalog-id-canonical-symbol platform-id rev) => :symbol
  (let* ((base (cond
                 ((and (symbol? platform-id) (fx> (string-length (symbol->string platform-id)) 0))
                  (symbol->string platform-id))
                 ((and (string? platform-id) (fx> (string-length platform-id) 0))
                  platform-id)
                 (else "machine")))
         (rv   (if (and (fixnum? rev) (fx>= rev 0)) (:- rev :fixnum) 0)))
    (string->symbol (string-append base ":" (number->string rv)))))

(def (machine-catalog-id-valid? cat-id) => :boolean
  (and (symbol? cat-id)
       (fx> (string-length (symbol->string cat-id)) 0)))

;; Law S-4: `UM-1f` Zero-Ghost-Wait Liveness.
;; When at FIFO head with ZERO active Kontinuum peers (`active-res == 0`,
;; `active-prim == 0`) and NO transient kernel pressure/swap spike, insufficient
;; live headroom or dirty-KV cushion CANNOT be resolved by waiting 300s in a
;; peer FIFO queue — admission MUST fail closed immediately.
(def (uma-zero-ghost-wait-should-reject-now?
       (at-fifo-head? : :boolean)
       (pres-bad? : :boolean)
       (swap-bad? : :boolean)
       (active-res-mib : :fixnum)
       (active-primaries : :fixnum)
       (live-blk? : :boolean)
       (kv-blk? : :boolean)) => :boolean
  (and at-fifo-head?
       (not pres-bad?)
       (not swap-bad?)
       (fx= active-res-mib 0)
       (fx= active-primaries 0)
       (or live-blk? kv-blk?)))

(def (uma-zero-ghost-wait-admissible?
       (at-fifo-head? : :boolean)
       (pres-bad? : :boolean)
       (swap-bad? : :boolean)
       (active-res-mib : :fixnum)
       (active-primaries : :fixnum)
       (live-blk? : :boolean)
       (kv-blk? : :boolean)
       (action : :symbol)) => :boolean
  (if (uma-zero-ghost-wait-should-reject-now?
        at-fifo-head? pres-bad? swap-bad? active-res-mib active-primaries live-blk? kv-blk?)
    (not (eq? action 'queue-fifo-wait))
    #t))

;; Unified 4-law contract classifier (mirrors Quint & Lean 4 state verdict).
(def (serve-startup-contract-verdict
       (o1-ok? : :boolean)
       (accept-ok? : :boolean)
       (cat-ok? : :boolean)
       (uma-ok? : :boolean)) => :symbol
  (cond
    ((not o1-ok?)     +sd-verdict-reject-o1-budget+)
    ((not accept-ok?) +sd-verdict-reject-silent-hang+)
    ((not cat-ok?)    +sd-verdict-reject-catalog-id+)
    ((not uma-ok?)    +sd-verdict-reject-ghost-wait+)
    (else             +sd-verdict-admit+)))
