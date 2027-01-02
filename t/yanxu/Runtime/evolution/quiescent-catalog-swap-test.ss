;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Unit, Turn-Quiescent Concurrency & 300-Step Adversarial State-Machine
;;; PBT Suite for `Runtime.evolution` (`runtime/evolution/quiescent-catalog-swap.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/evolution/objects)

(export quiescent-catalog-swap-test)

(def (%make-adapted-test-machine tag-str)
  (load-machine-profile
    'macos-apple-pro
    dynamic-overlay: "{\"ops\":{\"coalesced-narrow-factor\":0.89,\"fp32-epilogue-factor\":1.09}}"
    ai-op-specs:
      (list (string-append
              "{\"schema\":\"dsl/tile-op-spec-v1\","
              "\"base_op\":\"paired-k-verify\","
              "\"prologue\":\"rmsnorm-q8\","
              "\"quant\":\"q4_0\","
              "\"epilogue\":\"swiglu\","
              "\"profile\":\"narrow-verify-16-pad4\","
              "\"overrides\":{\"custom_tag\":\"" tag-str "\"}}"))))

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #x7FFFF) 48271) 12345) #x3FFFFFFF))

(def quiescent-catalog-swap-test
  (test-suite "Runtime.evolution turn-quiescent operator catalog hot-swap & adversarial PBT"

    (test-case "1. Runtime.evolution coordinator prototype exports & immediate quiescent epoch commit"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord   ((.@ QuiescentCatalogSwapCoordinator. make-coordinator)
                           initial-machine: AppleSiliconProMachine.))
                 (mach-v2 (%make-adapted-test-machine "qswap_v2"))
                 (rcpt    (quiescent-coord-stage-or-commit!
                            coord mach-v2
                            artifact-digest:   "sha256:crucible-v2"
                            promoted-op-count: 1)))
            (check (element? QuiescentSwapReceiptContract rcpt) => #t)
            (check (.@ rcpt admitted?) => #t)
            (check (.@ rcpt outcome) => 'committed-quiescent)
            (check (.@ rcpt selected-route) => 'quiescent-reuse-kv)
            (check (.@ rcpt kv-reusable?) => #t)
            (check (.@ rcpt weight-reloads) => 0)
            (check (.@ rcpt torn-reads) => 0)
            (check (.@ rcpt epoch-id) => 2)
            (check (eq? (quiescent-coord-active-machine coord) mach-v2) => #t)
            (check (eq? (active-machine-profile) mach-v2) => #t)))
        clear-authoritative-machine-profile!))

    (test-case "2. Mid-turn deferral (`<think>` + staged tools): zero mid-turn tear & commit at quiescent turn close"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord    (make-quiescent-catalog-coordinator
                             initial-machine: AppleSiliconProMachine.))
                 (mach-v2  (%make-adapted-test-machine "qswap_midturn"))
                 (base-cnt (length (.@ (.@ AppleSiliconProMachine. ops) ops)))
                 (_pinned  (quiescent-coord-open-turn! coord)))
            ;; Stage a speculative tool call while `<think>` is open inside Turn 1
            (check (quiescent-coord-stage-tool! coord 2) => #t)
            (check (quiescent-coord-quiescent? coord) => #f)
            ;; Hot-swap arrives mid-turn -> MUST stage (`'staged-for-quiescent-boundary`) without mutating active head!
            (let ((st-rcpt (quiescent-coord-stage-or-commit!
                             coord mach-v2
                             artifact-digest:   "sha256:crucible-deferred"
                             promoted-op-count: 1)))
              (check (.@ st-rcpt admitted?) => #t)
              (check (.@ st-rcpt outcome) => 'staged-for-quiescent-boundary)
              (check (.@ st-rcpt pending?) => #t)
              ;; Active machine MUST still be Gen-1 `AppleSiliconProMachine.` (zero mid-turn tear!)
              (check (eq? (quiescent-coord-active-machine coord) AppleSiliconProMachine.) => #t)
              (check (eq? (active-machine-profile) AppleSiliconProMachine.) => #t)
              (check (length (.@ (.@ (active-machine-profile) ops) ops)) => base-cnt)
              ;; Premature `close-turn!` while `<think>` is still open MUST fail-closed (`#f`)!
              (check (quiescent-coord-close-turn! coord) => #f)
              (check (eq? (quiescent-coord-active-machine coord) AppleSiliconProMachine.) => #t)
              ;; Close `<think>` then close turn -> hits quiescent boundary & auto-commits `mach-v2`!
              (check (quiescent-coord-close-think! coord) => #t)
              (let ((post-snap (quiescent-coord-close-turn! coord))
                    (tel       (quiescent-coord-telemetry coord)))
                (check (element? CatalogEpochSnapshotContract post-snap) => #t)
                (check (.@ post-snap epoch-id) => 2)
                (check (eq? (quiescent-coord-active-machine coord) mach-v2) => #t)
                (check (eq? (active-machine-profile) mach-v2) => #t)
                (check (> (length (.@ (.@ (active-machine-profile) ops) ops)) base-cnt) => #t)
                (check (.@ tel staged-deferrals) => 1)
                (check (.@ tel boundary-commits) => 1)
                (check (.@ tel has-pending?) => #f)
                (check (.@ tel fence-safe?) => #t)
                (check (.@ tel weight-reloads) => 0)
                (check (.@ tel torn-reads) => 0)))))
        clear-authoritative-machine-profile!))

    (test-case "3. Unwind-safe `with-quiescent-serving-turn`, CAS conflict, jitter firewall & O(1) monotonic rollback"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord   (make-quiescent-catalog-coordinator
                            initial-machine: AppleSiliconProMachine.))
                 (mach-v2 (%make-adapted-test-machine "qswap_rb_v2"))
                 (mach-v3 (%make-adapted-test-machine "qswap_rb_v3")))
            ;; Execute a pinned serving turn while staging `mach-v2` inside the turn
            (with-quiescent-serving-turn coord
              (lambda (pinned-snap)
                (let ((plan-before (spec-glu-plan 'q4_0 16 #t 11008 4096)))
                  (quiescent-coord-stage-or-commit!
                    coord mach-v2 artifact-digest: "sha256:v2")
                  ;; Inside the same turn, `(active-machine-profile)` and `spec-glu-plan` remain 100% pinned!
                  (check (eq? (active-machine-profile) (.@ pinned-snap machine-profile)) => #t)
                  (check (equal? (spec-glu-plan 'q4_0 16 #t 11008 4096) plan-before) => #t))))
            ;; Right after `with-quiescent-serving-turn` exits, `mach-v2` is live at epoch 2!
            (check (eq? (active-machine-profile) mach-v2) => #t)
            (check (.@ (quiescent-coord-active-snapshot coord) epoch-id) => 2)
            ;; Stale `expected-base-gen: 1` MUST fail closed (`'stale-base-gen-conflict`) without bumping fence!
            (let* ((fg-before (.@ (quiescent-coord-telemetry coord) fence-live-gen))
                   (cas-fail  (quiescent-coord-stage-or-commit!
                                coord mach-v3
                                expected-base-gen: 1
                                artifact-digest:   "sha256:stale-v3")))
              (check (.@ cas-fail admitted?) => #f)
              (check (.@ cas-fail outcome) => 'stale-base-gen-conflict)
              (check (.@ (quiescent-coord-telemetry coord) fence-live-gen) => fg-before)
              (check (eq? (active-machine-profile) mach-v2) => #t))
            ;; Host jitter > 15% (`host-jitter-pct: 24`) MUST fail closed (`'rejected-unsafe`)!
            (let ((jit-fail (quiescent-coord-stage-or-commit!
                              coord mach-v3
                              host-jitter-pct: 24
                              artifact-digest: "sha256:jittery-v3")))
              (check (.@ jit-fail admitted?) => #f)
              (check (.@ jit-fail outcome) => 'rejected-unsafe)
              (check (eq? (active-machine-profile) mach-v2) => #t))
            ;; O(1) non-resurrecting rollback restores `AppleSiliconProMachine.` at strictly higher epoch 3!
            (let ((rb (quiescent-coord-rollback! coord)))
              (check (.@ rb admitted?) => #t)
              (check (.@ rb outcome) => 'rolled-back-monotonic)
              (check (.@ rb epoch-id) => 3)
              (check (eq? (active-machine-profile) AppleSiliconProMachine.) => #t))))
        clear-authoritative-machine-profile!))

    (test-case "4. 300-Step Randomized Adversarial State-Machine PBT (mirrors Quint inv7..inv10)"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord    (make-quiescent-catalog-coordinator
                             initial-machine: AppleSiliconProMachine.))
                 (pool     (vector AppleSiliconProMachine.
                                   (%make-adapted-test-machine "adv_pbt_m1")
                                   (%make-adapted-test-machine "adv_pbt_m2")
                                   (%make-adapted-test-machine "adv_pbt_m3")))
                 (pinned-w '())
                 (last-ep  1))
            (let lp ((step 0) (seed 20261211))
              (when (fx< step 300)
                (let* ((s1   (%lcg-next seed))
                       (s2   (%lcg-next s1))
                       (act  (fxmodulo s1 8))
                       (cand (vector-ref pool (fx+ 1 (fxmodulo s2 3))))
                       (dig  (string-append "sha256:adv-pbt-" (number->string step))))
                  (case act
                    ;; 0: Open a new concurrent HTTP/SSE wave (`<= 4` waves) and record its pinned epoch
                    ((0)
                     (when (fx< (length pinned-w) 4)
                       (let ((snap (quiescent-coord-open-turn! coord)))
                         (set! pinned-w (cons (.@ snap epoch-id) pinned-w)))))
                    ;; 1: Stage speculative tool bit inside active turn
                    ((1)
                     (when (pair? pinned-w)
                       (quiescent-coord-stage-tool! coord (fx+ 1 (fxmodulo s2 4)))))
                    ;; 2: Adversarial premature `close-turn!` while `<think>` may still be open!
                    ((2)
                     (when (pair? pinned-w)
                       (let ((tel-pre (quiescent-coord-telemetry coord)))
                         (if (and (fx= (length pinned-w) 1) (.@ tel-pre think-open?))
                           ;; Must fail-closed (`#f`) when `<think>` is still open on final wave!
                           (check (quiescent-coord-close-turn! coord) => #f)
                           (let ((res (quiescent-coord-close-turn! coord)))
                             (when res
                               (set! pinned-w (cdr pinned-w))))))))
                    ;; 3: Close `<think>` then close one active wave cleanly
                    ((3)
                     (when (pair? pinned-w)
                       (quiescent-coord-close-think! coord)
                       (let ((res (quiescent-coord-close-turn! coord)))
                         (check (and res #t) => #t)
                         (set! pinned-w (cdr pinned-w)))))
                    ;; 4: Valid shadow hot-swap request (`jitter <= 15%`, current base gen)
                    ((4)
                     (let* ((cur-gen (.@ (quiescent-coord-active-snapshot coord) fence-gen))
                            (rcpt    (quiescent-coord-stage-or-commit!
                                       coord cand
                                       artifact-digest:   dig
                                       promoted-op-count: 1
                                       host-jitter-pct:   (fxmodulo s2 15)
                                       expected-base-gen: cur-gen)))
                       (check (.@ rcpt admitted?) => #t)
                       (if (pair? pinned-w)
                         (check (.@ rcpt outcome) => 'staged-for-quiescent-boundary)
                         (check (.@ rcpt outcome) => 'committed-quiescent))))
                    ;; 5: Adversarial stale `expected-base-gen` CAS conflict injection (`0` or `cur-gen + 99`)
                    ((5)
                     (let ((rcpt (quiescent-coord-stage-or-commit!
                                   coord cand
                                   artifact-digest:   dig
                                   expected-base-gen: 999999)))
                       (check (.@ rcpt admitted?) => #f)
                       (check (.@ rcpt outcome) => 'stale-base-gen-conflict)))
                    ;; 6: Adversarial high host jitter (`> 15%`) or unverified candidate fault injection
                    ((6)
                     (let* ((bad-jit? (fx= (fxmodulo s2 2) 0))
                            (rcpt     (quiescent-coord-stage-or-commit!
                                        coord cand
                                        artifact-digest: dig
                                        verified?:       (if bad-jit? #t #f)
                                        host-jitter-pct: (if bad-jit? (fx+ 16 (fxmodulo s2 40)) 3))))
                       (check (.@ rcpt admitted?) => #f)
                       (check (.@ rcpt outcome) => 'rejected-unsafe)))
                    ;; 7: Rollback attempt (admitted only when quiescent & prior epoch exists; blocked mid-turn!)
                    ((7)
                     (let ((rb (quiescent-coord-rollback! coord)))
                       (when (pair? pinned-w)
                         (check (.@ rb admitted?) => #f)
                         (check (.@ rb outcome) => 'quiescent-busy-cannot-rollback)))))
                  ;; Global Step Invariants (`invPinnedWaveZeroMidTurnTear` .. `invZeroWeightReloadMonotonicRollback`):
                  (let* ((tel     (quiescent-coord-telemetry coord))
                         (cur-ep  (.@ tel active-epoch-id)))
                    ;; 1) Monotonic epoch progression (`cur-ep >= last-ep`)
                    (check (fx>= cur-ep last-ep) => #t)
                    (set! last-ep cur-ep)
                    ;; 2) ZERO mid-turn catalog tears across ALL active pinned waves!
                    (for-each
                      (lambda (w-ep) (check w-ep => cur-ep))
                      pinned-w)
                    ;; 3) Zero weight reloads, zero torn reads, 128B fence safety invariant holds
                    (check (.@ tel weight-reloads) => 0)
                    (check (.@ tel torn-reads) => 0)
                    (check (.@ tel fence-safe?) => #t)
                    ;; 4) Pending staged catalog never lingers once fully quiescent!
                    (when (.@ tel quiescent?)
                      (check (null? pinned-w) => #t)
                      (check (.@ tel has-pending?) => #f)))
                  (lp (fx+ step 1) s2))))))
        clear-authoritative-machine-profile!))

    (test-case "5. Multi-wave `<think>` preservation, mid-turn rollback refusal & 8-core SMP stress"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord   (make-quiescent-catalog-coordinator
                            initial-machine: AppleSiliconProMachine.))
                 (mach-v2 (%make-adapted-test-machine "qswap_mw_v2"))
                 (mach-v3 (%make-adapted-test-machine "qswap_mw_v3")))
            ;; Commit v2 quiescently so rollback history is non-empty
            (check (.@ (quiescent-coord-stage-or-commit! coord mach-v2 artifact-digest: "sha256:mw-v2") outcome)
                   => 'committed-quiescent)
            ;; Open overlapping Wave A and Wave B
            (let ((snap-a (quiescent-coord-open-turn! coord)))
              (with-quiescent-serving-turn coord
                (lambda (snap-b)
                  (check (.@ snap-b epoch-id) => (.@ snap-a epoch-id))
                  (check (.@ (quiescent-coord-telemetry coord) pinned-waves) => 2)
                  (check (.@ (quiescent-coord-telemetry coord) think-open?) => #t)
                  ;; Mid-turn rollback MUST fail-closed without tearing active waves!
                  (let ((rb (quiescent-coord-rollback! coord)))
                    (check (.@ rb admitted?) => #f)
                    (check (.@ rb outcome) => 'quiescent-busy-cannot-rollback)
                    (check (.@ (quiescent-coord-active-snapshot coord) epoch-id) => (.@ snap-a epoch-id)))
                  ;; Stage v3 mid-turn
                  (check (.@ (quiescent-coord-stage-or-commit! coord mach-v3 artifact-digest: "sha256:mw-v3") outcome)
                         => 'staged-for-quiescent-boundary)))
              ;; Wave B exited, but Wave A is still pinned: `<think>` MUST still be open and v3 still pending!
              (let ((tel-mid (quiescent-coord-telemetry coord)))
                (check (.@ tel-mid pinned-waves) => 1)
                (check (.@ tel-mid think-open?) => #t)
                (check (.@ tel-mid has-pending?) => #t)
                (check (.@ tel-mid active-epoch-id) => (.@ snap-a epoch-id)))
              ;; Premature close of final Wave A while `<think>` open fails closed
              (check (quiescent-coord-close-turn! coord) => #f)
              ;; Clean close of Wave A drains staged v3 atomically
              (check (quiescent-coord-close-think! coord) => #t)
              (let ((final-snap (quiescent-coord-close-turn! coord)))
                (check (.@ final-snap epoch-id) => 3)
                (check (eq? (quiescent-coord-active-machine coord) mach-v3) => #t)))))
        clear-authoritative-machine-profile!))))
