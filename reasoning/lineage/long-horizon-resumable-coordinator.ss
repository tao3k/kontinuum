;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified 6-Plane Long-Horizon Resumable Runtime Coordinator
;;; (`runtime/evolution/long-horizon-resumable-coordinator.ss`):
;;;
;;; Composes Wave-10D (`+long-horizon-lineage-ascent-evolution`: Ceilings XIX-XXI
;;; + Defects M6/M7) and Wave-10E (`+long-horizon-resumable-branch-governor`:
;;; Ceilings XXII-XXIV + Defects M8/M9) into a single pure-Gambit, zero-FFI
;;; runtime governor suitable for driving real live LLM episodes (e.g.,
;;; `OpenJEV-4B` via `open-model-session` or `ConcurrentBatchServer.`) over
;;; arbitrary multi-episode horizons:
;;;   - Ceiling XIX: Sub-horizon causal excision & O(1) milestone sealing
;;;   - Ceiling XX : Stratified Ascent semi-naive delta + M6 epoch fence
;;;   - Ceiling XXI: Dual-sealed Pareto evolution + M7 Goodhart firewall
;;;   - Ceiling XXII: Hierarchical A/B alternating atomic crash-resumable ring
;;;   - Ceiling XXIII: Speculative parallel branch isolation + M8 winner fence
;;;   - Ceiling XXIV: Open-world non-stationary drift + M9 dirty-cone re-verify
;;;
;;; Extreme Separation Guarantee:
;;;   - 100% pure Gerbil/Gambit, ZERO C/FFI imports, ZERO benchmark code.
;;;   - Live LLM inference is injected via a pure Scheme closure callback
;;;     `(llm-episode-fn episode-idx sealed-summary dirty-mask world-epoch)`.

(import :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        "long-horizon-coordinator.ss"
        :std/sync/atomic)

(export
  make-lh-resumable-runtime
  lh-rt-base
  lh-rt-resume-ring
  lh-rt-branch-gov
  lh-rt-world-drift
  lh-rt-effect-ledger
  lh-rt-handoff-firewall
  lh-rt-config-fence
  lh-rt-open-turn!
  lh-rt-close-think!
  lh-rt-close-turn!
  lh-rt-hot-reload-config!
  lh-rt-alloc-gdn-slot!
  lh-rt-release-gdn-slot!
  lh-rt-episode-step!
  lh-rt-fork-speculative-branches!
  lh-rt-commit-branch-winner!
  lh-rt-stage-tool-effect!
  lh-rt-abort-tool-staging!
  lh-rt-retry-idempotent-tool!
  lh-rt-guarded-rewind-compensate-tools!
  lh-rt-emit-handoff-envelope
  lh-rt-admit-handoff-envelope!
  lh-rt-seal-durable-milestone!
  lh-rt-seal-thinking-milestone!
  lh-rt-simulate-crash-and-resume!
  lh-rt-apply-world-drift!
  lh-rt-surgical-reverify!
  lh-rt-run-governed-llm-episodes!
  lh-rt-run-stress-workload!
  lh-rt-summary)

;; Unified runtime state vector (6 slots):
;;   0: base 3-plane coordinator (Wave-10D)
;;   1: resume-ring slab         (Ceiling XXII)
;;   2: branch-gov slab          (Ceiling XXIII + M8)
;;   3: world-drift slab         (Ceiling XXIV + M9)
;;   4: telemetry slab           (s64vector 8)
;;        0: episodes-executed
;;        1: crashes-recovered
;;        2: branches-forked-total
;;        3: dead-branches-excised
;;        4: tokens-saved-by-excision
;;        5: prompt-tokens-governed
;;        6: prompt-tokens-flat-equiv
;;        7: sealed-episode-count
;;   5: sealed-history-box       (box of compact milestone summary strings, O(max-slots))

(def (make-lh-resumable-runtime
       (k-max +LH-DEFAULT-K-MAX+)
       (max-step-drift +LH-DEFAULT-MAX-STEP-DRIFT+)
       (max-active-bytes +LH-DEFAULT-MAX-ACTIVE-BYTES+)
       (domain-cap +ASCENT-DEFAULT-DOMAIN-CAP+)
       (resume-max-slots +HLHR-DEFAULT-MAX-SLOTS+)
       (resume-slot-bytes +HLHR-DEFAULT-SLOT-BYTES+)
       (max-branches +SLBI-DEFAULT-MAX-BRANCHES+)
       (init-world-mask #b11111111)
       (max-handoff-slots +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+))
  (let ((base    (make-long-horizon-coordinator
                   k-max max-step-drift max-active-bytes domain-cap 1 1000 4096 16))
        (ring    (resume-ring-create resume-max-slots resume-slot-bytes))
        (bgov    (branch-gov-create max-branches))
        (wdr     (world-drift-create init-world-mask))
        (telem   (make-s64vector 10 0))
        (ledger  (tool-effect-ledger-create))
        (handoff (causal-handoff-create max-handoff-slots init-world-mask))
        (cfence  (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
    (vector base ring bgov wdr telem (make-atomic-box '()) ledger handoff cfence)))

(def (lh-rt-base rt) (vector-ref rt 0))
(def (lh-rt-resume-ring rt) (vector-ref rt 1))
(def (lh-rt-branch-gov rt) (vector-ref rt 2))
(def (lh-rt-world-drift rt) (vector-ref rt 3))
(def (%lh-rt-telem rt) (vector-ref rt 4))
(def (%lh-rt-hist-box rt) (vector-ref rt 5))
(def (lh-rt-effect-ledger rt) (vector-ref rt 6))
(def (lh-rt-handoff-firewall rt) (vector-ref rt 7))
(def (lh-rt-config-fence rt) (vector-ref rt 8))

;; Ceiling XXX (M22a-M22c): Turn-quiescent config pinning & GDN slot governance.
(def (lh-rt-open-turn! rt)
  (turn-config-fence-open-turn! (lh-rt-config-fence rt)))

(def (lh-rt-close-think! rt)
  (turn-config-fence-close-think! (lh-rt-config-fence rt)))

(def (lh-rt-close-turn! rt)
  (turn-config-fence-close-turn! (lh-rt-config-fence rt)))

(def (lh-rt-hot-reload-config! rt enable-thinking? proj-mode gdn-target)
  (turn-config-fence-apply-reload! (lh-rt-config-fence rt) enable-thinking? proj-mode gdn-target))

(def (lh-rt-alloc-gdn-slot! rt slot)
  (turn-config-fence-alloc-gdn-slot! (lh-rt-config-fence rt) slot))

(def (lh-rt-release-gdn-slot! rt slot)
  (turn-config-fence-release-gdn-slot! (lh-rt-config-fence rt) slot))

;; Advance one sub-horizon reasoning step under M6 + Lineage bounds.
(def (lh-rt-episode-step! rt step-drift delta-fact-mask fact-epoch branch-alive?)
  (let ((ok? (lh-coord-step! (lh-rt-base rt) step-drift delta-fact-mask fact-epoch branch-alive?)))
    (when ok?
      (let ((t (%lh-rt-telem rt)))
        (s64vector-set! t 0 (fx+ (s64vector-ref t 0) 1))))
    ok?))

;; Fork `n-branches` isolated speculative branches (Ceiling XXIII, clamped <= max-branches).
;; Returns the number of branches actually admitted.
(def (lh-rt-fork-speculative-branches! rt n-branches)
  (let ((bgov (lh-rt-branch-gov rt))
        (t    (%lh-rt-telem rt)))
    (if (branch-gov-fork! bgov n-branches)
      (begin
        (s64vector-set! t 2 (fx+ (s64vector-ref t 2) n-branches))
        n-branches)
      0)))

;; Atomically commit the verified speculative branch winner under Defect M8 fence,
;; bulk-excising all sibling losers and lock-stepping M10 staged tool promotion.
(def (lh-rt-commit-branch-winner! rt branch-epoch delta-mask verified? (tool-pos 0))
  (let* ((bgov   (lh-rt-branch-gov rt))
         (ledger (lh-rt-effect-ledger rt))
         (before-excised (branch-gov-excised-losers bgov))
         (ok?    (branch-gov-commit-winner! bgov branch-epoch verified? delta-mask))
         (after-excised (branch-gov-excised-losers bgov))
         (t      (%lh-rt-telem rt)))
    (when (fx> after-excised before-excised)
      (s64vector-set! t 3 (fx+ (s64vector-ref t 3) (fx- after-excised before-excised))))
    (if ok?
      (when (fx> (tool-effect-ledger-staged-mask ledger) 0)
        (tool-effect-ledger-commit-winner!
          ledger (tool-effect-ledger-epoch ledger) #t tool-pos))
      (when (fx> (tool-effect-ledger-staged-mask ledger) 0)
        (tool-effect-ledger-abort-staging! ledger)))
    ok?))

;; Plane 7 (Ceiling XXV / M10): Dry-run speculative tool staging & compensation ledger.
(def (lh-rt-stage-tool-effect! rt eff-bit (irreversible? #f))
  (tool-effect-ledger-stage! (lh-rt-effect-ledger rt) eff-bit irreversible?))

(def (lh-rt-abort-tool-staging! rt)
  (tool-effect-ledger-abort-staging! (lh-rt-effect-ledger rt)))

(def (lh-rt-retry-idempotent-tool! rt eff-bit (irreversible? #f) (tool-pos 0))
  (tool-effect-ledger-retry-idempotent!
    (lh-rt-effect-ledger rt) eff-bit irreversible? tool-pos))

;; Plane 7 x M15 x M18b: Guarded rewind floor check + atomic inverse compensation.
(def (lh-rt-guarded-rewind-compensate-tools! rt target-pos sse-flushed-pos rewind-mask)
  (tool-effect-ledger-guarded-rewind-compensate!
    (lh-rt-effect-ledger rt) target-pos sse-flushed-pos rewind-mask))

;; Plane 8 (Ceiling XXVI / M11 + M16 + M18a): Constant-size typed causal-contract handoff.
(def (lh-rt-emit-handoff-envelope rt (fact-subset #f) (payload-slots 1) (verified? #t) (think-closed? #t))
  (causal-handoff-emit-envelope
    (lh-rt-handoff-firewall rt)
    (lh-rt-effect-ledger rt)
    fact-subset payload-slots verified? think-closed?))

(def (lh-rt-admit-handoff-envelope! rt env)
  (causal-handoff-admit-envelope!
    (lh-rt-handoff-firewall rt)
    env
    (lh-rt-effect-ledger rt)))

;; Seal a verified milestone across ALL 6 planes:
;;   1. Check Defect M9 open-world drift gate (`world-drift-attempt-commit!`).
;;      If the current world has unverified dirty facts or stale epoch, fail closed!
;;   2. Seal in Wave-10D 3-plane coordinator (Lineage + Ascent + Evolution lock-step).
;;   3. Append & radix-fold into Ceiling XXII alternating A/B crash-resumable ring.
;;   4. Retain at most `max-slots` compact milestone summaries in O(1) RAM.
(def (lh-rt-seal-durable-milestone! rt claim-world-epoch claim-mask verified?
                                    folded-bytes (summary-text #f))
  (let* ((wdr  (lh-rt-world-drift rt))
         (base (lh-rt-base rt))
         (ring (lh-rt-resume-ring rt))
         (t    (%lh-rt-telem rt)))
    (if (not verified?)
      #f
      (let ((w-ok? (world-drift-attempt-commit! wdr claim-world-epoch claim-mask)))
        (if (not w-ok?)
          #f
          (let ((b-ok? (lh-coord-seal-milestone! base #t folded-bytes)))
            (if (not b-ok?)
              #f
              (begin
                (resume-ring-append-commit! ring #t)
                (when (fx>= (resume-ring-active-slots ring) 4)
                  (resume-ring-radix-fold! ring 4))
                (s64vector-set! t 7 (fx+ (s64vector-ref t 7) 1))
                (when (string? summary-text)
                  (let ((hb (%lh-rt-hist-box rt)))
                    (atomic-box-update! hb
                      (lambda (prev)
                        (let* ((cur  (cons summary-text prev))
                               (keep (min 4 (length cur))))
                          (let take-k ((xs cur) (k keep) (acc '()))
                            (if (or (fx<= k 0) (null? xs))
                              (reverse acc)
                              (take-k (cdr xs) (fx- k 1) (cons (car xs) acc)))))))))
                #t))))))))

;; M16 Closed-Think Milestone Seal Gate (`REQ-TCLR-4` / Lean Thm 9-10):
;; Refuses to seal any thinking-enabled turn whose `</think>` never closed,
;; guaranteeing `contaminated-milestones == 0`.
(def (lh-rt-seal-thinking-milestone! rt claim-world-epoch claim-mask verified?
                                     enable-thinking? think-closed?
                                     folded-bytes (summary-text #f))
  (let ((t (%lh-rt-telem rt)))
    (if (and enable-thinking? (not think-closed?))
      (begin
        (s64vector-set! t 8 (fx+ (s64vector-ref t 8) 1))
        #f)
      (lh-rt-seal-durable-milestone!
        rt claim-world-epoch claim-mask verified? folded-bytes summary-text))))

;; Inject an asynchronous mid-write power/process crash and verify atomic A/B resume
;; restores 100% of durable milestones with 0 corruption while dropping volatile M10 staging.
(def (lh-rt-simulate-crash-and-resume! rt)
  (let ((ring   (lh-rt-resume-ring rt))
        (ledger (lh-rt-effect-ledger rt))
        (t      (%lh-rt-telem rt)))
    (resume-ring-crash-mid-write! ring 1)
    (tool-effect-ledger-crash-resume! ledger)
    (let ((ok? (resume-ring-atomic-resume! ring)))
      (when ok?
        (s64vector-set! t 1 (fx+ (s64vector-ref t 1) 1)))
      ok?)))

;; Inject an open-world external environment shift invalidating `invalidated-mask`
;; (Ceiling XXIV + M9 lock-stepped with Ceiling XXVI + M11 handoff firewall).
(def (lh-rt-apply-world-drift! rt invalidated-mask)
  (causal-handoff-world-shift! (lh-rt-handoff-firewall rt) invalidated-mask)
  (world-drift-external-shift! (lh-rt-world-drift rt) invalidated-mask))

;; Surgically re-verify ONLY the dirty cone (`reverify-mask`), lock-stepping M9 + M11.
(def (lh-rt-surgical-reverify! rt reverify-mask)
  (causal-handoff-surgical-reverify! (lh-rt-handoff-firewall rt) reverify-mask)
  (world-drift-surgical-reverify! (lh-rt-world-drift rt) reverify-mask #t))

;; Drive a real multi-episode live LLM loop through the unified 6-plane governor.
;; `episode-specs` is a list of plists/vectors:
;;   #(episode-id prompt-core dead-think-text fact-bit fork-k world-shift-mask crash-after?)
;; `llm-call-fn` takes `(prompt-text max-tokens)` and returns `(values output-text prompt-toks gen-toks elapsed-ms)`.
;; Returns an alist comparing Governed vs Flat-Equivalent context growth & invariants.
(def (lh-rt-run-governed-llm-episodes! rt episode-specs llm-call-fn (max-gen-tokens 24))
  (let ((t (%lh-rt-telem rt))
        (hb (%lh-rt-hist-box rt))
        (outputs '())
        (flat-context "")
        (total-gov-prompt-toks 0)
        (total-gov-gen-toks 0)
        (total-gov-ms 0.0)
        (total-flat-chars 0)
        (total-gov-chars 0)
        (m8-stale-blocked 0)
        (m9-stale-blocked 0))
    (for-each
      (lambda (ep)
        (let* ((ep-id      (vector-ref ep 0))
               (core-q     (vector-ref ep 1))
               (dead-txt   (vector-ref ep 2))
               (fact-bit   (vector-ref ep 3))
               (fork-k     (vector-ref ep 4))
               (shift-mask (vector-ref ep 5))
               (crash?     (vector-ref ep 6))
               (wdr        (lh-rt-world-drift rt))
               (bgov       (lh-rt-branch-gov rt))
               (base       (lh-rt-base rt)))
          ;; 1. External open-world shift (if scheduled on this episode)
          (when (not (fx= shift-mask 0))
            (let ((old-wep (world-drift-epoch wdr)))
              (lh-rt-apply-world-drift! rt shift-mask)
              ;; Adversarial probe: stale-world commit MUST be blocked by M9
              (unless (lh-rt-seal-durable-milestone! rt old-wep shift-mask #t 1024 #f)
                (set! m9-stale-blocked (fx+ m9-stale-blocked 1)))
              ;; Surgical re-verification of ONLY the dirty cone
              (lh-rt-surgical-reverify! rt shift-mask)))
          ;; 2. Dead-branch excision before LLM read: flat baseline drags dead-txt forever,
          ;;    whereas Kontinuum excises dead attempts so LLM sees ONLY O(1) sealed milestones!
          (when (and (string? dead-txt) (> (string-length dead-txt) 0))
            (lh-coord-excise-dead-branch! base)
            (set! flat-context (string-append flat-context "\n[DEAD-ATTEMPT] " dead-txt)))
          ;; 3. Speculative parallel branch fork (Ceiling XXIII) + M8 winner fence
          (let ((bep (branch-gov-committed-epoch bgov)))
            (lh-rt-fork-speculative-branches! rt fork-k)
            ;; Build compact O(1) governed prompt from sealed A/B milestone summaries
            (let* ((sealed-prefix
                     (if (null? (atomic-box-ref hb))
                       "Sealed state: [init]."
                       (apply string-append
                              "Sealed milestones (O(1)): "
                              (map (lambda (s) (string-append "[" s "] ")) (atomic-box-ref hb)))))
                   (gov-prompt (string-append sealed-prefix "\nTask " ep-id ": " core-q)))
              (set! flat-context (string-append flat-context "\nTask " ep-id ": " core-q))
              (set! total-gov-chars (fx+ total-gov-chars (string-length gov-prompt)))
              (set! total-flat-chars (fx+ total-flat-chars (string-length flat-context)))
              ;; Invoke live LLM callback (OpenJEV-4B Metal or mock in pure unit tests)
              (let-values (((out-txt ptoks gtoks ms) (llm-call-fn gov-prompt max-gen-tokens)))
                (set! total-gov-prompt-toks (fx+ total-gov-prompt-toks ptoks))
                (set! total-gov-gen-toks (fx+ total-gov-gen-toks gtoks))
                (set! total-gov-ms (+ total-gov-ms ms))
                (set! flat-context (string-append flat-context "\nReply: " out-txt))
                ;; Advance sub-horizon step & admit verified fact under M6 fence
                (lh-rt-episode-step! rt 1 fact-bit (lh-coord-epoch base) #t)
                ;; Commit verified branch winner under M8 epoch fence
                (lh-rt-commit-branch-winner! rt bep fact-bit #t)
                ;; Adversarial probe: delayed stale sibling replay MUST be blocked by M8
                (unless (lh-rt-commit-branch-winner! rt bep fact-bit #t)
                  (set! m8-stale-blocked (fx+ m8-stale-blocked 1)))
                ;; Seal durable A/B milestone across all 6 planes
                (let ((compact (string-append ep-id "=>"
                                 (substring out-txt 0 (min 48 (string-length out-txt))))))
                  (lh-rt-seal-durable-milestone!
                    rt (world-drift-epoch wdr) fact-bit #t 1024 compact))
                ;; Optional mid-write crash & atomic A/B recovery probe (Ceiling XXII)
                (when crash?
                  (lh-rt-simulate-crash-and-resume! rt))
                (set! outputs (cons (list ep-id ptoks gtoks ms out-txt) outputs)))))))
      episode-specs)
    (s64vector-set! t 5 total-gov-prompt-toks)
    (s64vector-set! t 6 (max total-gov-prompt-toks
                             (fxquotient (fx* total-gov-prompt-toks total-flat-chars)
                                         (max 1 total-gov-chars))))
    (s64vector-set! t 4 (fx- (s64vector-ref t 6) total-gov-prompt-toks))
    (append (lh-rt-summary rt)
            (list (cons 'gov-prompt-toks total-gov-prompt-toks)
                  (cons 'gov-gen-toks total-gov-gen-toks)
                  (cons 'gov-total-ms total-gov-ms)
                  (cons 'gov-prompt-chars total-gov-chars)
                  (cons 'flat-equiv-chars total-flat-chars)
                  (cons 'm8-stale-blocked-probes m8-stale-blocked)
                  (cons 'm9-stale-blocked-probes m9-stale-blocked)
                  (cons 'episode-outputs (reverse outputs))))))

;; Deterministic pure-Gambit stress harness over `horizon-steps` exercising ALL 6
;; ceilings (XIX-XXIV) and ALL 4 cross-plane defects (M6, M7, M8, M9) + crashes.
(def (lh-rt-run-stress-workload! rt horizon-steps)
  (let ((base (lh-rt-base rt))
        (bgov (lh-rt-branch-gov rt))
        (wdr  (lh-rt-world-drift rt)))
    (let lp ((step 1) (seg-steps 0))
      (if (fx> step horizon-steps)
        (lh-rt-summary rt)
        (let* ((bit (arithmetic-shift 1 (fxremainder step 8)))
               (cur-ep (lh-coord-epoch base)))
          (cond
           ;; Every 29 steps: open-world environment shift + M9 stale block + surgical reverify
           ((fx= (fxremainder step 29) 0)
            (let ((old-wep (world-drift-epoch wdr)))
              (lh-rt-apply-world-drift! rt bit)
              (lh-rt-seal-durable-milestone! rt old-wep bit #t 1024 #f)
              (lh-rt-surgical-reverify! rt bit))
            (lp (fx+ step 1) seg-steps))
           ;; Every 23 steps: crash mid-write + atomic A/B recovery
           ((fx= (fxremainder step 23) 0)
            (lh-rt-simulate-crash-and-resume! rt)
            (lp (fx+ step 1) seg-steps))
           ;; Every 17 steps: dead-branch backtrack + M6 stale admission probe
           ((fx= (fxremainder step 17) 0)
            (lh-coord-excise-dead-branch! base)
            (lh-coord-admit-fact! base bit cur-ep #f)
            (lp (fx+ step 1) 0))
           ;; Every 13 steps: fork 4 speculative branches, commit winner, replay stale sibling (M8)
           ((fx= (fxremainder step 13) 0)
            (let ((bep (branch-gov-committed-epoch bgov)))
              (lh-rt-fork-speculative-branches! rt 4)
              (lh-rt-commit-branch-winner! rt bep bit #t)
              (lh-rt-commit-branch-winner! rt bep bit #t))
            (lp (fx+ step 1) seg-steps))
           ;; Seal durable milestone at segment boundary (every 6 steps)
           ((fx>= seg-steps 6)
            (lh-rt-seal-durable-milestone! rt (world-drift-epoch wdr) bit #t 1536 #f)
            (lp (fx+ step 1) 0))
           ;; Regular verified step + periodic M7 Goodhart probe
           (else
            (lh-rt-episode-step! rt 2 bit cur-ep #t)
            (when (fx= (fxremainder step 11) 0)
              (lh-coord-evaluate-policy! base 12 #t (fx- (lh-coord-epoch base) 1) #f 2 1 600 3072))
            (lp (fx+ step 1) (fx+ seg-steps 1)))))))))

(def (lh-rt-summary rt)
  (let* ((base    (lh-rt-base rt))
         (bs      (lh-coord-summary base))
         (ring    (lh-rt-resume-ring rt))
         (bgov    (lh-rt-branch-gov rt))
         (wdr     (lh-rt-world-drift rt))
         (ledger  (lh-rt-effect-ledger rt))
         (handoff (lh-rt-handoff-firewall rt))
         (cfence  (lh-rt-config-fence rt))
         (t       (%lh-rt-telem rt)))
    (list
      (cons 'total-steps (s64vector-ref bs 0))
      (cons 'sealed-milestones (s64vector-ref bs 1))
      (cons 'peak-drift (s64vector-ref bs 2))
      (cons 'peak-bytes (s64vector-ref bs 3))
      (cons 'dead-reads (s64vector-ref bs 4))
      (cons 'excised-branches (s64vector-ref bs 5))
      (cons 'phantoms (s64vector-ref bs 6))
      (cons 'redundant-derivations (s64vector-ref bs 7))
      (cons 'm6-blocked (s64vector-ref bs 8))
      (cons 'm7-rejected (s64vector-ref bs 9))
      (cons 'goodhart-accepted (s64vector-ref bs 10))
      (cons 'evo-promotions (s64vector-ref bs 11))
      (cons 'resume-active-slots (resume-ring-active-slots ring))
      (cons 'resume-durable-milestones (resume-ring-durable-milestones ring))
      (cons 'resume-active-bytes (resume-ring-active-bytes ring))
      (cons 'resume-lost-milestones (resume-ring-lost-milestones ring))
      (cons 'resume-corrupt-recoveries (resume-ring-corrupt-recoveries ring))
      (cons 'resume-compactions (resume-ring-compactions ring))
      (cons 'crashes-recovered (s64vector-ref t 1))
      (cons 'branch-winners (branch-gov-committed-winners bgov))
      (cons 'branch-excised-losers (branch-gov-excised-losers bgov))
      (cons 'branch-leaks (branch-gov-cross-branch-leaks bgov))
      (cons 'm8-rejected-stale (branch-gov-rejected-stale bgov))
      (cons 'world-epoch (world-drift-epoch wdr))
      (cons 'world-shifts (world-drift-shifts wdr))
      (cons 'world-stale-commits (world-drift-stale-commits wdr))
      (cons 'm9-blocked-stale (world-drift-blocked-stale wdr))
      (cons 'world-surgical-reverifies (world-drift-surgical-reverifies wdr))
      (cons 'world-clean-cone-wasted (world-drift-clean-cone-wasted wdr))
      (cons 'world-dirty-mask (world-drift-dirty-mask wdr))
      (cons 'm16-unclosed-think-blocked (s64vector-ref t 8))
      (cons 'm16-contaminated-milestones (s64vector-ref t 9))
      (cons 'effect-ledger-safe? (tool-effect-ledger-safe? ledger))
      (cons 'handoff-firewall-safe? (causal-handoff-safe? handoff))
      (cons 'tool-blocked-replays (tool-effect-ledger-blocked-replays ledger))
      (cons 'tool-compensations (tool-effect-ledger-compensations-count ledger))
      (cons 'tool-irreversible-floor (tool-effect-ledger-irreversible-floor ledger))
      (cons 'tool-floor-breaches-blocked (tool-effect-ledger-blocked-floor-breaches ledger))
      (cons 'handoff-accepted (causal-handoff-accepted-count handoff))
      (cons 'handoff-rejected (causal-handoff-rejected-count handoff))
      (cons 'handoff-ghost-tool-blocked (causal-handoff-ghost-tool-blocked handoff))
      (cons 'handoff-unclosed-think-blocked (causal-handoff-unclosed-think-blocked handoff))
      (cons 'config-fence-safe? (turn-config-fence-safe? cfence))
      (cons 'config-live-gen (turn-config-fence-active-gen cfence))
      (cons 'config-pinned-gen (turn-config-fence-pinned-gen cfence))
      (cons 'config-gdn-soft-limit (turn-config-fence-soft-limit cfence))
      (cons 'config-gdn-draining-pinned (turn-config-fence-draining-pinned-count cfence)))))
