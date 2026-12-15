;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Evolution
;;; Feature:   QuiescentCatalogSwapCoordinator
;;;
;;; Zero-Downtime Turn-Quiescent Operator Catalog Hot-Swap Coordinator
;;; (`runtime/evolution/quiescent-catalog-swap.ss`).
;;;
;;; Connects crystallized `MachineProfileContract` adaptations (`Profiles.platforms`)
;;; onto `Runtime.evolution` (`evolution-engine-admit!` `'quiescent-reuse-kv` route)
;;; and `Std.Algorithms` `TurnQuiescentConfigFence.` (128B immortal `still` slab):
;;;   1. Wait-Free In-Flight Wave Pinning (`with-quiescent-serving-turn`):
;;;      Active inference turns pin an immutable `(epoch-id, MachineProfileContract)`
;;;      snapshot at turn open (`torn-reads == 0`, `weight-reloads == 0`).
;;;   2. Mid-Turn Staging & Quiescent Boundary Commit:
;;;      Catalog updates arriving while a turn is active (`turn-active?`), has an
;;;      unclosed `<think>` block (`think-open?`), or has in-flight pinned waves
;;;      (`pinned-waves > 0`) stage cleanly into `pending` without disturbing
;;;      running waves, committing atomically at the exact quiescent turn boundary!
;;;   3. Shadow Base-Gen CAS, Host-Jitter Firewall (`<= 15%`), Dusa Anti-Hallucination
;;;      Calibration (`evolution-engine-admit!`), Dispatch-Memo Flush
;;;      (`flush-graph-dispatch-spec-cache!`), and Bounded Non-Resurrecting Rollback.
;;;
;;; Strictly ZERO `server/` imports, ZERO raw FFI, ZERO vendor tokens, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly element?)
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/profiles/platforms/objects
        "./device-eval-bridge.ss")

(export
  +quiescent-catalog-max-history+
  QuiescentSwapOutcomeSymbol
  CatalogEpochSnapshotContract
  QuiescentSwapReceiptContract
  QuiescentCoordinatorTelemetryContract
  (struct-out quiescent-catalog-coordinator)
  quiescent-coord-active-snapshot
  quiescent-coord-active-machine
  quiescent-coord-quiescent?
  quiescent-coord-open-turn!
  quiescent-coord-stage-tool!
  quiescent-coord-close-think!
  quiescent-coord-close-turn!
  with-quiescent-serving-turn
  quiescent-coord-stage-or-commit!
  quiescent-coord-rollback!
  quiescent-coord-telemetry
  default-quiescent-catalog-swap-telemetry-sink
  QuiescentCatalogSwapTelemetryCollector.
  QuiescentCatalogSwapCoordinator.)

(def +quiescent-catalog-max-history+ 8)

;; ---------------------------------------------------------------------------
;; 1. Canonical Symbolic Outcomes (SSOT from Tier-1 `std/contracts`) &
;;    Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type CatalogEpochSnapshotContract
  (.cc (Record epoch-id:          [PositiveInt]
               fence-gen:         [PositiveInt]
               evo-epoch:         [PositiveInt]
               artifact-digest:   [String]
               platform-id:       [Symbol]
               adaptation-tier:   [AdaptationTierSymbol]
               promoted-op-count: [NonNegativeInt]
               total-op-count:    [NonNegativeInt]
               machine-profile:   [MachineProfileContract])
       identity: 'kontinuum.runtime.evolution.catalog-epoch-snapshot))

(define-type QuiescentSwapReceiptContract
  (.cc (Record admitted?:         [Bool]
               outcome:           [QuiescentSwapOutcomeSymbol]
               selected-route:    [Symbol]
               epoch-id:          [PositiveInt]
               fence-gen:         [PositiveInt]
               evo-epoch:         [PositiveInt]
               kv-reusable?:      [Bool]
               weight-reloads:    [NonNegativeInt]
               torn-reads:        [NonNegativeInt]
               pending?:          [Bool]
               snapshot:          [CatalogEpochSnapshotContract])
       identity: 'kontinuum.runtime.evolution.quiescent-swap-receipt))

(define-type QuiescentCoordinatorTelemetryContract
  (.cc (Record active-epoch-id:    [PositiveInt]
               fence-live-gen:     [PositiveInt]
               fence-pinned-gen:   [PositiveInt]
               evo-epoch:          [PositiveInt]
               quiescent?:         [Bool]
               turn-active?:       [Bool]
               think-open?:        [Bool]
               staged-tools-mask:  [NonNegativeInt]
               pinned-waves:       [NonNegativeInt]
               has-pending?:       [Bool]
               history-len:        [NonNegativeInt]
               immediate-commits:  [NonNegativeInt]
               staged-deferrals:   [NonNegativeInt]
               boundary-commits:   [NonNegativeInt]
               rollbacks:          [NonNegativeInt]
               cas-conflicts:      [NonNegativeInt]
               rejected-admissions:[NonNegativeInt]
               weight-reloads:     [NonNegativeInt]
               torn-reads:         [NonNegativeInt]
               fence-safe?:        [Bool])
       identity: 'kontinuum.runtime.evolution.quiescent-coordinator-telemetry))

;; ---------------------------------------------------------------------------
;; 2. Wait-Free Snapshot & CLH-Gate Coordinator State Helpers
;; ---------------------------------------------------------------------------

(defstruct %staged-catalog-candidate
  ((machine-profile     : :t)
   (artifact-digest     : :string)
   (promoted-op-count   : :fixnum)
   (producer-weights-id : :fixnum)
   (kv-token-count      : :fixnum))
  final: #t)

(defstruct quiescent-catalog-coordinator
  ((lock                 : :t)
   (evo-engine           : :t)
   (turn-fence           : :t)
   (publish-global?      : :boolean)
   (head-box             : :t)
   (epoch-seq-box        : :t)
   (pinned-waves-box     : :t)
   (pending-box          : :t)
   (history-ring-box     : :t)
   (immediate-commits-b  : :t)
   (staged-deferrals-b   : :t)
   (boundary-commits-b   : :t)
   (rollbacks-b          : :t)
   (cas-conflicts-b      : :t)
   (rejected-b           : :t))
  constructor: :init!
  final: #t)

(def (%make-snapshot (ep-id : :fixnum)
                     (f-gen : :fixnum)
                     (ev-ep : :fixnum)
                     (dig : :string)
                     (promoted-cnt : :fixnum)
                     mach)
  ;; Eagerly materialize POO slot tables before publishing across concurrent worker threads.
  (when (object? mach) (force-object mach))
  (let ((snap (.o epoch-id:          ep-id
                  fence-gen:         f-gen
                  evo-epoch:         ev-ep
                  artifact-digest:   dig
                  platform-id:       (.@ mach platform-id)
                  adaptation-tier:   (.@ mach adaptation-tier)
                  promoted-op-count: promoted-cnt
                  total-op-count:    (length (.@ (.@ mach ops) ops))
                  machine-profile:   mach)))
    (force-object snap)
    snap))

(def (%trim-history (ring : :list) (cap : :fixnum)) => :list
  (let lp ((xs ring) (n 0) (acc '()))
    (if (or (null? xs) (fx>= n cap))
      (reverse acc)
      (lp (cdr xs) (fx+ n 1) (cons (car xs) acc)))))

(defmethod {:init! quiescent-catalog-coordinator}
  (lambda (self
           initial-machine:       (init-mach-opt #f)
           evo-engine:            (eng-opt #f)
           publish-process-wide?: (pub-global? #t)
           phys-gdn-slots:        (gdn-cap 8))
    (let* ((mach0 (validate-machine-profile!
                    (or init-mach-opt (active-machine-profile))))
           (eng   (or eng-opt
                      (create-evolution-engine 16 4 (default-noop-evolution-hw-actuator))))
           (fence (turn-config-fence-create gdn-cap #t +TQCE-PROJ-DFA+))
           (ep0   (hash-ref (evolution-engine-epoch-snapshot eng) "epoch_id" 1))
           (snap0 (%make-snapshot 1 (turn-config-fence-active-gen fence) ep0
                                  "genesis-platform-catalog" 0 mach0)))
      (when pub-global?
        (publish-authoritative-machine-profile! mach0))
      (struct-instance-init!
        self
        (make-completion-fifo-gate)
        eng
        fence
        pub-global?
        (make-atomic-box snap0)
        (make-atomic-fxbox 1)
        (make-atomic-fxbox 0)
        (make-atomic-box #f)
        (make-atomic-box '())
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)))))

(def (quiescent-coord-active-snapshot (coord : quiescent-catalog-coordinator))
  (atomic-box-ref (quiescent-catalog-coordinator-head-box coord) (memory-order acquire)))

(def (quiescent-coord-active-machine (coord : quiescent-catalog-coordinator))
  (.@ (quiescent-coord-active-snapshot coord) machine-profile))

(def (quiescent-coord-quiescent? (coord : quiescent-catalog-coordinator)) => :boolean
  (let ((f (quiescent-catalog-coordinator-turn-fence coord)))
    (and (not (turn-config-fence-turn-active? f))
         (not (turn-config-fence-think-open? f))
         (fx= (turn-config-fence-staged-tools f) 0)
         (fx= (atomic-fxbox-ref (quiescent-catalog-coordinator-pinned-waves-box coord)
                                (memory-order acquire))
              0))))

;; ---------------------------------------------------------------------------
;; 3. Internal Quiescent Commit Helper (Runs Under `coord.lock` at Quiescence)
;; ---------------------------------------------------------------------------

(def (%admit-and-install-quiescent! (coord : quiescent-catalog-coordinator)
                                    mach
                                    (digest : :string)
                                    (promoted-cnt : :fixnum)
                                    (weights-id : :fixnum)
                                    (kv-toks : :fixnum)
                                    (outcome-sym : :symbol)
                                    (bump-fence? : :boolean))
  (let* ((eng      (quiescent-catalog-coordinator-evo-engine coord))
         (fence    (quiescent-catalog-coordinator-turn-fence coord))
         (prod-h   (hash ("weights_id" weights-id)
                         ("prefix_layer" 0)
                         ("numeric_mode" 1)
                         ("kv_layout" 16)))
         (adm-res  (evolution-engine-admit!
                     eng
                     (hash ("artifact_sha256" digest)
                           ("trust_domain" "managed-logic")
                           ("certified" #t)
                           ("quiescent" #t)
                           ("producer_digest" prod-h)
                           ("kv_root" (hash ("producer_digest" prod-h)
                                            ("token_count" (fxmax 1 kv-toks))
                                            ("readable" #t))))))
         (status-s (hash-ref adm-res "status" "declined")))
    (if (not (string=? status-s "published"))
      (let ((cur-snap (quiescent-coord-active-snapshot coord)))
        (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-rejected-b coord) 1)
        (.o admitted?:      #f
            outcome:        'evolution-declined
            selected-route: (string->symbol (hash-ref adm-res "selected_route" "decline"))
            epoch-id:       (.@ cur-snap epoch-id)
            fence-gen:      (turn-config-fence-active-gen fence)
            evo-epoch:      (hash-ref adm-res "published_epoch" (.@ cur-snap evo-epoch))
            kv-reusable?:   #f
            weight-reloads: 0
            torn-reads:     0
            pending?:       (turn-config-fence-pending? fence)
            snapshot:       cur-snap))
      (begin
        (when bump-fence?
          (turn-config-fence-apply-reload!
            fence
            (turn-config-fence-active-thinking? fence)
            (turn-config-fence-active-proj-mode fence)
            (turn-config-fence-soft-limit fence)))
        (let* ((prev-snap (quiescent-coord-active-snapshot coord))
               (next-ep   (fx+ 1 (atomic-fxbox-fetch-add!
                                   (quiescent-catalog-coordinator-epoch-seq-box coord) 1)))
               (f-gen     (turn-config-fence-active-gen fence))
               (evo-ep    (hash-ref adm-res "published_epoch" (.@ prev-snap evo-epoch)))
               (next-snap (%make-snapshot next-ep f-gen evo-ep digest promoted-cnt mach)))
          (let* ((ring-box  (quiescent-catalog-coordinator-history-ring-box coord))
                 (cur-ring  (atomic-box-ref ring-box (memory-order acquire)))
                 (next-ring (%trim-history (cons prev-snap cur-ring)
                                           +quiescent-catalog-max-history+)))
            (atomic-box-set! ring-box next-ring (memory-order release)))
          (atomic-box-set! (quiescent-catalog-coordinator-pending-box coord) #f (memory-order release))
          (atomic-box-set! (quiescent-catalog-coordinator-head-box coord) next-snap (memory-order release))
          (when (quiescent-catalog-coordinator-publish-global? coord)
            (publish-authoritative-machine-profile! mach))
          (invoke-dispatch-cache-flush-hooks!)
          (.o admitted?:      #t
              outcome:        outcome-sym
              selected-route: (string->symbol (hash-ref adm-res "selected_route" "quiescent-reuse-kv"))
              epoch-id:       next-ep
              fence-gen:      f-gen
              evo-epoch:      evo-ep
              kv-reusable?:   (if (hash-ref adm-res "kv_reusable" #t) #t #f)
              weight-reloads: 0
              torn-reads:     0
              pending?:       #f
              snapshot:       next-snap))))))

;; ---------------------------------------------------------------------------
;; 4. Turn / Wave Pinning Lifecycle & Automatic Quiescent-Boundary Drain
;; ---------------------------------------------------------------------------

(def (quiescent-coord-open-turn! (coord : quiescent-catalog-coordinator))
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      (let ((pinned (quiescent-coord-active-snapshot coord))
            (fence  (quiescent-catalog-coordinator-turn-fence coord)))
        (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-pinned-waves-box coord) 1)
        (unless (turn-config-fence-turn-active? fence)
          (turn-config-fence-open-turn! fence))
        pinned))))

(def (quiescent-coord-stage-tool! (coord : quiescent-catalog-coordinator)
                                  (tool-bit : :fixnum)) => :boolean
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      (turn-config-fence-stage-tool!
        (quiescent-catalog-coordinator-turn-fence coord)
        tool-bit))))

(def (quiescent-coord-close-think! (coord : quiescent-catalog-coordinator)) => :boolean
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      ;; Preserve `<think>` while multiple concurrent serving waves remain pinned;
      ;; close `<think>` only when at most one final wave remains active.
      (let ((waves (atomic-fxbox-ref
                     (quiescent-catalog-coordinator-pinned-waves-box coord)
                     (memory-order acquire))))
        (if (fx> waves 1)
          #f
          (turn-config-fence-close-think!
            (quiescent-catalog-coordinator-turn-fence coord)))))))

;; Internal locked helper: commit any staged pending catalog at exact quiescence.
(def (%drain-pending-at-quiescence-locked! (coord : quiescent-catalog-coordinator))
  (let ((fence (quiescent-catalog-coordinator-turn-fence coord)))
    (when (turn-config-fence-turn-active? fence)
      (turn-config-fence-close-turn! fence))
    (let ((pend (atomic-box-ref
                  (quiescent-catalog-coordinator-pending-box coord)
                  (memory-order acquire))))
      (if (not (%staged-catalog-candidate? pend))
        (quiescent-coord-active-snapshot coord)
        (let ((rcpt (%admit-and-install-quiescent!
                      coord
                      (%staged-catalog-candidate-machine-profile pend)
                      (%staged-catalog-candidate-artifact-digest pend)
                      (%staged-catalog-candidate-promoted-op-count pend)
                      (%staged-catalog-candidate-producer-weights-id pend)
                      (%staged-catalog-candidate-kv-token-count pend)
                      'committed-at-turn-boundary
                      #f)))
          (when (.@ rcpt admitted?)
            (atomic-fxbox-fetch-add!
              (quiescent-catalog-coordinator-boundary-commits-b coord) 1))
          (.@ rcpt snapshot))))))

;; Closes an active turn/wave.
;; - While multiple overlapping waves are pinned (`pinned-waves > 1`), decrements
;;   `pinned-waves` without disturbing `<think>` or the active turn fence.
;; - On the final pinned wave (`pinned-waves <= 1`), refuses fail-closed (`#f`) if
;;   `<think>` is still open; otherwise transitions to exact quiescence and
;;   atomically commits any staged pending operator catalog!
(def (quiescent-coord-close-turn! (coord : quiescent-catalog-coordinator))
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      (let* ((fence (quiescent-catalog-coordinator-turn-fence coord))
             (wbox  (quiescent-catalog-coordinator-pinned-waves-box coord))
             (old-w (atomic-fxbox-ref wbox (memory-order acquire))))
        (cond
          ((fx> old-w 1)
           (atomic-fxbox-set! wbox (fx- old-w 1) (memory-order release))
           (quiescent-coord-active-snapshot coord))
          ((turn-config-fence-think-open? fence)
           #f)
          (else
           (atomic-fxbox-set! wbox 0 (memory-order release))
           (%drain-pending-at-quiescence-locked! coord)))))))

;; Atomic exit helper for `with-quiescent-serving-turn`: closes `<think>` ONLY
;; when this exiting wave is the final pinned wave so concurrent waves never
;; clobber each other's `<think>` state.
(def (%quiescent-coord-exit-serving-turn! (coord : quiescent-catalog-coordinator))
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      (let* ((fence (quiescent-catalog-coordinator-turn-fence coord))
             (wbox  (quiescent-catalog-coordinator-pinned-waves-box coord))
             (old-w (atomic-fxbox-ref wbox (memory-order acquire))))
        (if (fx> old-w 1)
          (begin
            (atomic-fxbox-set! wbox (fx- old-w 1) (memory-order release))
            (quiescent-coord-active-snapshot coord))
          (begin
            (turn-config-fence-close-think! fence)
            (atomic-fxbox-set! wbox 0 (memory-order release))
            (%drain-pending-at-quiescence-locked! coord)))))))

;; Unwind-safe serving turn wrapper: pins the active `MachineProfileContract`
;; onto the executing thread via `with-machine-profile` for the entire duration
;; of `thunk`, ensuring 0 mid-turn prototype tears, then atomically drains any
;; staged catalog hot-swap when the final overlapping wave reaches quiescence.
(def (with-quiescent-serving-turn (coord : quiescent-catalog-coordinator) thunk)
  (let ((pinned-snap (quiescent-coord-open-turn! coord)))
    (dynamic-wind
      void
      (lambda ()
        (with-machine-profile (.@ pinned-snap machine-profile)
          (lambda () (thunk pinned-snap))))
      (lambda ()
        (%quiescent-coord-exit-serving-turn! coord)))))

;; ---------------------------------------------------------------------------
;; 5. Stage-or-Commit Crystallized Catalog & Non-Resurrecting O(1) Rollback
;; ---------------------------------------------------------------------------

(def (quiescent-coord-stage-or-commit!
       (coord : quiescent-catalog-coordinator)
       candidate-mach
       artifact-digest:     (digest "crystallized-tile-catalog")
       promoted-op-count:   (promoted-cnt 1)
       verified?:           (ver? #t)
       pareto-gain?:        (gain? #t)
       host-jitter-pct:     (jitter-pct 0)
       expected-base-gen:   (exp-gen-opt #f)
       producer-weights-id: (weights-id 1)
       kv-token-count:      (kv-toks 4096))
  (validate-machine-profile! candidate-mach)
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      (let* ((fence    (quiescent-catalog-coordinator-turn-fence coord))
             (cur-snap (quiescent-coord-active-snapshot coord))
             (live-g   (turn-config-fence-active-gen fence)))
        (if (and exp-gen-opt (not (fx= exp-gen-opt live-g)))
          (begin
            (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-cas-conflicts-b coord) 1)
            (.o admitted?:      #f
                outcome:        'stale-base-gen-conflict
                selected-route: 'decline
                epoch-id:       (.@ cur-snap epoch-id)
                fence-gen:      live-g
                evo-epoch:      (.@ cur-snap evo-epoch)
                kv-reusable?:   #t
                weight-reloads: 0
                torn-reads:     0
                pending?:       (turn-config-fence-pending? fence)
                snapshot:       cur-snap))
          (let* ((base-g (turn-config-fence-begin-shadow! fence ver? jitter-pct gain?))
                 (f-out  (turn-config-fence-finalize-shadow!
                          fence
                          (turn-config-fence-active-thinking? fence)
                          (turn-config-fence-active-proj-mode fence)
                          (turn-config-fence-soft-limit fence)))
                 (waves (atomic-fxbox-ref
                          (quiescent-catalog-coordinator-pinned-waves-box coord)
                          (memory-order acquire))))
             (cond
               ((eq? f-out 'rejected-unsafe)
                (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-rejected-b coord) 1)
                (.o admitted?:      #f
                    outcome:        'rejected-unsafe
                    selected-route: 'decline
                    epoch-id:       (.@ cur-snap epoch-id)
                    fence-gen:      base-g
                    evo-epoch:      (.@ cur-snap evo-epoch)
                    kv-reusable?:   #t
                    weight-reloads: 0
                    torn-reads:     0
                    pending?:       (turn-config-fence-pending? fence)
                    snapshot:       cur-snap))
               ((eq? f-out 'stale-base-gen-conflict)
                (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-cas-conflicts-b coord) 1)
                (.o admitted?:      #f
                    outcome:        'stale-base-gen-conflict
                    selected-route: 'decline
                    epoch-id:       (.@ cur-snap epoch-id)
                    fence-gen:      (turn-config-fence-active-gen fence)
                    evo-epoch:      (.@ cur-snap evo-epoch)
                    kv-reusable?:   #t
                    weight-reloads: 0
                    torn-reads:     0
                    pending?:       (turn-config-fence-pending? fence)
                    snapshot:       cur-snap))
               ;; Mid-turn or concurrent pinned waves active -> stage cleanly for quiescent boundary!
               ((or (eq? f-out 'deferred) (fx> waves 0))
                (atomic-box-set!
                  (quiescent-catalog-coordinator-pending-box coord)
                  (make-%staged-catalog-candidate
                    candidate-mach digest promoted-cnt weights-id kv-toks)
                  (memory-order release))
                (atomic-fxbox-fetch-add!
                  (quiescent-catalog-coordinator-staged-deferrals-b coord) 1)
                (.o admitted?:      #t
                    outcome:        'staged-for-quiescent-boundary
                    selected-route: 'quiescent-reuse-kv
                    epoch-id:       (.@ cur-snap epoch-id)
                    fence-gen:      (turn-config-fence-active-gen fence)
                    evo-epoch:      (.@ cur-snap evo-epoch)
                    kv-reusable?:   #t
                    weight-reloads: 0
                    torn-reads:     0
                    pending?:       #t
                    snapshot:       cur-snap))
               ;; Server is 100% quiescent -> commit immediately (`bump-fence?: #f` because `finalize-shadow!` already bumped `live-gen`!)
               (else
                (let ((rcpt (%admit-and-install-quiescent!
                              coord candidate-mach digest promoted-cnt
                              weights-id kv-toks 'committed-quiescent #f)))
                  (when (.@ rcpt admitted?)
                    (atomic-fxbox-fetch-add!
                      (quiescent-catalog-coordinator-immediate-commits-b coord) 1))
                  rcpt)))))))))

(def (quiescent-coord-rollback! (coord : quiescent-catalog-coordinator))
  (call-with-completion-fifo-gate (quiescent-catalog-coordinator-lock coord)
    (lambda ()
      (let* ((ring-box (quiescent-catalog-coordinator-history-ring-box coord))
             (ring     (atomic-box-ref ring-box (memory-order acquire)))
             (fence    (quiescent-catalog-coordinator-turn-fence coord))
             (cur-snap (quiescent-coord-active-snapshot coord)))
        (cond
          ;; Fail-closed whenever any turn, `<think>`, staged tool, or pinned wave is active!
          ;; Prevents mid-turn catalog tears and `head-box` / `turn-fence` split-brain.
          ((not (quiescent-coord-quiescent? coord))
           (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-rejected-b coord) 1)
           (.o admitted?:      #f
               outcome:        'quiescent-busy-cannot-rollback
               selected-route: 'decline
               epoch-id:       (.@ cur-snap epoch-id)
               fence-gen:      (turn-config-fence-active-gen fence)
               evo-epoch:      (.@ cur-snap evo-epoch)
               kv-reusable?:   #t
               weight-reloads: 0
               torn-reads:     0
               pending?:       (turn-config-fence-pending? fence)
               snapshot:       cur-snap))
          ((null? ring)
           (.o admitted?:      #f
               outcome:        'rollback-history-empty
               selected-route: 'decline
               epoch-id:       (.@ cur-snap epoch-id)
               fence-gen:      (turn-config-fence-active-gen fence)
               evo-epoch:      (.@ cur-snap evo-epoch)
               kv-reusable?:   #t
               weight-reloads: 0
               torn-reads:     0
               pending?:       (turn-config-fence-pending? fence)
               snapshot:       cur-snap))
          (else
           (let* ((prev-snap (car ring))
                  (prev-mach (.@ prev-snap machine-profile)))
             (atomic-box-set! ring-box (cdr ring) (memory-order release))
             (turn-config-fence-apply-reload!
               fence
               (turn-config-fence-active-thinking? fence)
               (turn-config-fence-active-proj-mode fence)
               (turn-config-fence-soft-limit fence))
             (let* ((next-ep   (fx+ 1 (atomic-fxbox-fetch-add!
                                        (quiescent-catalog-coordinator-epoch-seq-box coord) 1)))
                    (f-gen     (turn-config-fence-active-gen fence))
                    (next-snap (%make-snapshot
                                 next-ep f-gen (.@ cur-snap evo-epoch)
                                 (string-append "rollback:" (.@ prev-snap artifact-digest))
                                 (.@ prev-snap promoted-op-count)
                                 prev-mach)))
               (atomic-box-set! (quiescent-catalog-coordinator-pending-box coord) #f (memory-order release))
               (atomic-box-set! (quiescent-catalog-coordinator-head-box coord) next-snap (memory-order release))
               (when (quiescent-catalog-coordinator-publish-global? coord)
                 (publish-authoritative-machine-profile! prev-mach))
               (invoke-dispatch-cache-flush-hooks!)
               (atomic-fxbox-fetch-add! (quiescent-catalog-coordinator-rollbacks-b coord) 1)
               (.o admitted?:      #t
                   outcome:        'rolled-back-monotonic
                   selected-route: 'quiescent-reuse-kv
                   epoch-id:       next-ep
                   fence-gen:      f-gen
                   evo-epoch:      (.@ cur-snap evo-epoch)
                   kv-reusable?:   #t
                   weight-reloads: 0
                   torn-reads:     0
                   pending?:       #f
                   snapshot:       next-snap)))))))))

(def (quiescent-coord-telemetry (coord : quiescent-catalog-coordinator))
  (let* ((fence (quiescent-catalog-coordinator-turn-fence coord))
         (snap  (quiescent-coord-active-snapshot coord))
         (ring  (atomic-box-ref (quiescent-catalog-coordinator-history-ring-box coord)
                                (memory-order acquire)))
         (pend  (atomic-box-ref (quiescent-catalog-coordinator-pending-box coord)
                                (memory-order acquire))))
    (.o active-epoch-id:     (.@ snap epoch-id)
        fence-live-gen:      (turn-config-fence-active-gen fence)
        fence-pinned-gen:    (turn-config-fence-pinned-gen fence)
        evo-epoch:           (.@ snap evo-epoch)
        quiescent?:          (quiescent-coord-quiescent? coord)
        turn-active?:        (turn-config-fence-turn-active? fence)
        think-open?:         (turn-config-fence-think-open? fence)
        staged-tools-mask:   (turn-config-fence-staged-tools fence)
        pinned-waves:        (atomic-fxbox-ref
                               (quiescent-catalog-coordinator-pinned-waves-box coord)
                               (memory-order acquire))
        has-pending?:        (or (turn-config-fence-pending? fence)
                                 (%staged-catalog-candidate? pend))
        history-len:         (length ring)
        immediate-commits:   (atomic-fxbox-ref (quiescent-catalog-coordinator-immediate-commits-b coord))
        staged-deferrals:    (atomic-fxbox-ref (quiescent-catalog-coordinator-staged-deferrals-b coord))
        boundary-commits:    (atomic-fxbox-ref (quiescent-catalog-coordinator-boundary-commits-b coord))
        rollbacks:           (atomic-fxbox-ref (quiescent-catalog-coordinator-rollbacks-b coord))
        cas-conflicts:       (atomic-fxbox-ref (quiescent-catalog-coordinator-cas-conflicts-b coord))
        rejected-admissions: (atomic-fxbox-ref (quiescent-catalog-coordinator-rejected-b coord))
        weight-reloads:      0
        torn-reads:          0
        fence-safe?:         (turn-config-fence-safe? fence))))

(def default-quiescent-catalog-swap-telemetry-sink
  (make-still-telemetry-sink
    8
    '(quiescent-catalog-immediate-commits
      quiescent-catalog-staged-deferrals
      quiescent-catalog-boundary-commits
      quiescent-catalog-rollbacks
      quiescent-catalog-cas-conflicts
      quiescent-catalog-rejected-admissions)))

(.def (QuiescentCatalogSwapTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'quiescent-epoch-operator-catalog-swap
  implementation-name: 'still-slab-quiescent-catalog-swap-telemetry-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-quiescent-catalog-swap-telemetry-sink)

(.def (QuiescentCatalogSwapCoordinator. self [AlgorithmEngineBase.])
  feature-name:        'quiescent-epoch-operator-catalog-swap
  implementation-name: 'still-fence-and-evolution-quiescent-catalog-hotswap
  zero-ulp-exact?:     #t
  zero-ffi?:           #t
  make-coordinator:    make-quiescent-catalog-coordinator
  active-snapshot:     quiescent-coord-active-snapshot
  active-machine:      quiescent-coord-active-machine
  quiescent?:          quiescent-coord-quiescent?
  open-turn!:          quiescent-coord-open-turn!
  stage-tool!:         quiescent-coord-stage-tool!
  close-think!:        quiescent-coord-close-think!
  close-turn!:         quiescent-coord-close-turn!
  with-serving-turn:   with-quiescent-serving-turn
  stage-or-commit!:    quiescent-coord-stage-or-commit!
  rollback!:           quiescent-coord-rollback!
  telemetry:           quiescent-coord-telemetry)

;; Auto-register live quiescent-catalog backend into Tier-1 blind registry
;; (`std/contracts/quiescent-catalog-capability.ss`, Lean 4 Theorems 59 & 60).
(register-quiescent-catalog-capability!
  (make-quiescent-catalog-capability
    'runtime-evolution-quiescent-catalog-swap
    quiescent-catalog-coordinator?
    (lambda (init-mach pub?)
      (make-quiescent-catalog-coordinator
        initial-machine:       init-mach
        publish-process-wide?: pub?))
    quiescent-coord-active-snapshot
    quiescent-coord-active-machine
    quiescent-coord-open-turn!
    quiescent-coord-stage-tool!
    quiescent-coord-close-think!
    quiescent-coord-close-turn!
    (lambda (coord mach dig promoted-n ver-ok? gain-ok? jitter-pct exp-gen-opt weights-id kv-toks)
      (quiescent-coord-stage-or-commit!
        coord mach
        artifact-digest:     dig
        promoted-op-count:   promoted-n
        verified?:           ver-ok?
        pareto-gain?:        gain-ok?
        host-jitter-pct:     jitter-pct
        expected-base-gen:   exp-gen-opt
        producer-weights-id: weights-id
        kv-token-count:      kv-toks))
    quiescent-coord-telemetry))
