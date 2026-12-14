;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/decision-head-runtime
;;; Feature:   Decision-Head serving runtime lifecycle converged directly onto
;;;            Gerbil native `:std/sync/atomic` and `:std/sync/mutex-guard`:
;;;            wait-free atomic telemetry counters, exact-once CAS policy-epoch
;;;            synchronization, closed-guarded PackStore persistence and fact
;;;            fences, bounded LRU prefix-cache eviction, and fault-isolated
;;;            exact-once teardown.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO `:t`/`Any`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-floor-gov?
                 substrate-floor-model-spec?
                 substrate-floor-model-spec-id
                 substrate-floor-verdict-admitted?
                 substrate-floor-admit-model!
                 substrate-floor-release-model!
                 substrate-floor-register-model-actuator!
                 substrate-floor-bind-aux-track!
                 substrate-floor-aux-track-binding)
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/http-plane/decision-collapse-coordinator
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-bridge
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-directory-files host-storage-file-exists? host-storage-file-type)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  +dh-default-max-sessions+
  +dh-think-end-tok-id+
  (struct-out live-decision-head-runtime)
  live-decision-head-runtime-req-count
  live-decision-head-runtime-rejected-count
  live-decision-head-runtime-evicted-count
  live-decision-head-runtime-last-head-ms
  live-decision-head-runtime-last-total-ms
  live-decision-head-runtime-total-ms-sum
  live-decision-head-runtime-weight-reloads
  live-decision-head-runtime-l2-auto-escalated-count
  live-decision-head-runtime-cross-plane-retracts
  live-decision-head-runtime-closed?
  live-decision-head-runtime-hibernated?
  live-decision-head-runtime-hibernate!
  live-decision-head-runtime-rehydrate!
  live-decision-head-runtime-vsync-slice-yields
  live-decision-head-runtime-last-chat-slice-us
  decision-head-runtime-policy-state-encode
  decision-head-runtime-sync-policy-epoch!
  decision-head-runtime-record-fast-hit!
  decision-head-runtime-record-slow-eval!
  decision-head-runtime-record-rejection!
  decision-head-runtime-record-escalation!
  decision-head-runtime-record-chat-slice!
  decision-head-runtime-acquire-session-cache-locked!
  discover-decision-head-gguf-and-tok
  open-live-decision-head-runtime
  live-decision-head-runtime-shutdown!
  live-decision-head-runtime-telemetry
  default-live-decision-head-runtime
  set-default-live-decision-head-runtime!
  decision-head-runtime-attach-floor-governor!
  decision-head-runtime-floor-governor-binding
  install-live-decision-head-runtime!
  shutdown-live-decision-head-runtime!
  live-decision-head-retract-facts!
  live-decision-head-reverify-facts!
  live-decision-head-commit-fact-change!
  live-decision-head-persist-l0!
  live-decision-head-hydrate-l0!)

(def +dh-default-max-sessions+ (profile-max-sessions 'generic))
(def +dh-think-end-tok-id+     (profile-think-end-token-id 'qwen))

(def (%strip-slash (p : :string))
  (let ((n (string-length p)))
    (if (and (fx> n 1) (char=? (string-ref p (fx- n 1)) #\/))
      (substring p 0 (fx- n 1))
      p)))

(def (%ms->us-fx (ms : :flonum)) => :fixnum
  (if (and (finite? ms) (>= ms 0.0))
    (fxmax 0 (inexact->exact (flround (fl* ms 1000.0))))
    0))

(def (%us-fx->ms (us : :fixnum)) => :flonum
  (fl/ (exact->inexact us) 1000.0))

(def (%run-isolated! (thunk : :procedure))
  (with-catch (lambda (_e) (void)) thunk))

;; Generic, zero-hardcode discovery of `<model-dir>` GGUF backbone and tokenizer.
(def (discover-decision-head-gguf-and-tok (model-dir : :string) (dtype-req : :string := "q4_0"))
  (if (or (fx= (string-length model-dir) 0) (not (host-storage-file-exists? model-dir)))
    (values #f #f)
    (let* ((base (if (eq? (host-storage-file-type model-dir) 'directory) (%strip-slash model-dir) #f)))
      (if (not base)
        (values (and (string-suffix? ".gguf" model-dir) model-dir) #f)
        (let* ((pref-req (string-append base "/backbone-" dtype-req ".gguf"))
               (pref-def (string-append base "/backbone-q4_0.gguf"))
               (gguf
                (cond
                 ((host-storage-file-exists? pref-req) pref-req)
                 ((host-storage-file-exists? pref-def) pref-def)
                 (else
                  (let lp ((fs (host-storage-directory-files base)))
                    (cond
                     ((null? fs) #f)
                     ((string-suffix? ".gguf" (car fs))
                      (string-append base "/" (car fs)))
                     (else (lp (cdr fs))))))))
               (tok-sub (string-append base "/tokenizer/tokenizer.json"))
               (tok-top (string-append base "/tokenizer.json"))
               (tok-path
                (cond
                 ((host-storage-file-exists? tok-sub) tok-sub)
                 ((host-storage-file-exists? tok-top) tok-top)
                 (else #f))))
          (values gguf tok-path))))))

(defstruct live-decision-head-runtime
  (model-dir model-name head sess device-mount mu
   max-sessions session-caches session-order
   req-count-box rejected-count-box evicted-count-box
   last-head-us-box last-total-us-box total-us-sum-box weight-reloads-box
   collapse-slab policy-state-box
   observer-id escalated-count-box cross-plane-retracts-box
   packstore-hydrated-entries packstore-last-gen closed-box
   vsync-slice-yields-box last-chat-slice-us-box)
  final: #t)

;; Side-table preserving exact 26-field `live-decision-head-runtime` struct ABI
;; while binding per-runtime physical hibernation/rehydration state.
(defstruct %dh-hib-state
  (hibernated-box gguf-path tok-path max-seq gdn-slots backend-profile)
  final: #t)

(def %dh-hib-mu  (make-completion-fifo-gate 'kont-dh-hib-meta))
(def %dh-hib-tbl (make-hash-table-eq weak-keys: #t))

(def (%dh-hib-state-for rt)
  (with-completion-fifo-gate %dh-hib-mu
    (hash-get %dh-hib-tbl rt)))

(def (%dh-hib-register! rt gguf tokp max-seq gdn-slots backend-profile)
  (with-completion-fifo-gate %dh-hib-mu
    (hash-put! %dh-hib-tbl rt
      (make-%dh-hib-state (make-atomic-fxbox 0) gguf tokp max-seq gdn-slots backend-profile))))

(def (%dh-hib-remove! rt)
  (with-completion-fifo-gate %dh-hib-mu
    (hash-remove! %dh-hib-tbl rt)))

;; Lock-free atomic telemetry accessors preserving 100% legacy field API.
(def (live-decision-head-runtime-req-count (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-req-count-box rt) 'acquire))

(def (live-decision-head-runtime-rejected-count (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-rejected-count-box rt) 'acquire))

(def (live-decision-head-runtime-evicted-count (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-evicted-count-box rt) 'acquire))

(def (live-decision-head-runtime-last-head-ms (rt : live-decision-head-runtime)) => :flonum
  (%us-fx->ms (atomic-fxbox-ref (live-decision-head-runtime-last-head-us-box rt) 'acquire)))

(def (live-decision-head-runtime-last-total-ms (rt : live-decision-head-runtime)) => :flonum
  (%us-fx->ms (atomic-fxbox-ref (live-decision-head-runtime-last-total-us-box rt) 'acquire)))

(def (live-decision-head-runtime-total-ms-sum (rt : live-decision-head-runtime)) => :flonum
  (%us-fx->ms (atomic-fxbox-ref (live-decision-head-runtime-total-us-sum-box rt) 'acquire)))

(def (live-decision-head-runtime-weight-reloads (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-weight-reloads-box rt) 'acquire))

(def (live-decision-head-runtime-l2-auto-escalated-count (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-escalated-count-box rt) 'acquire))

(def (live-decision-head-runtime-cross-plane-retracts (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-cross-plane-retracts-box rt) 'acquire))

(def (live-decision-head-runtime-closed? (rt : live-decision-head-runtime)) => :boolean
  (not (fx= (atomic-fxbox-ref (live-decision-head-runtime-closed-box rt) 'acquire) 0)))

(def (live-decision-head-runtime-hibernated? (rt : live-decision-head-runtime)) => :boolean
  (let ((hs (%dh-hib-state-for rt)))
    (and hs (not (fx= (atomic-fxbox-ref (%dh-hib-state-hibernated-box hs) 'acquire) 0)))))

(def (live-decision-head-runtime-vsync-slice-yields (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-vsync-slice-yields-box rt) 'acquire))

(def (live-decision-head-runtime-last-chat-slice-us (rt : live-decision-head-runtime)) => :fixnum
  (atomic-fxbox-ref (live-decision-head-runtime-last-chat-slice-us-box rt) 'acquire))

;; Deterministic packed fixnum code for `(proj-mode, enable-thinking?)`.
(def (decision-head-runtime-policy-state-encode (proj-mode : :symbol)
                                                (thinking? : :boolean)) => :fixnum
  (let ((pcode (cond
                 ((eq? proj-mode 'dfa-constrained) 1)
                 ((eq? proj-mode 'epistemic-graph) 2)
                 ((eq? proj-mode 'unconstrained)   3)
                 (else (fx+ 4 (fxand (equal?-hash proj-mode) #xFFFF))))))
    (fxior (fxarithmetic-shift-left pcode 1) (if thinking? 1 0))))

;; Exact-once lock-free CAS policy-epoch synchronization across fan-out actors.
(def (decision-head-runtime-sync-policy-epoch! (rt : live-decision-head-runtime)) => :boolean
  (if (live-decision-head-runtime-closed? rt)
    #f
    (let* ((cur-proj (active-serve-fact-projection-mode 'dfa-constrained))
           (cur-thk  (and (active-serve-enable-thinking? #t) #t))
           (desired  (decision-head-runtime-policy-state-encode cur-proj cur-thk))
           (pbox     (live-decision-head-runtime-policy-state-box rt))
           (dc       (live-decision-head-runtime-collapse-slab rt)))
      (let lp ()
        (let ((old (atomic-fxbox-ref pbox 'acquire)))
          (if (fx= old desired)
            #f
            (let ((prev (atomic-fxbox-compare-and-swap! pbox old desired 'acquire-release)))
              (if (fx= prev old)
                (begin
                  (when (epistemic-decision-collapse? dc)
                    (epistemic-decision-collapse-bump-policy-epoch! dc))
                  #t)
                (lp)))))))))

(def (decision-head-runtime-record-fast-hit! (rt : live-decision-head-runtime)
                                             (dt-ms : :flonum))
  (let ((dt-us (%ms->us-fx dt-ms)))
    (atomic-fxbox-fetch-add! (live-decision-head-runtime-req-count-box rt) 1 'acquire-release)
    (atomic-fxbox-set! (live-decision-head-runtime-last-head-us-box rt) 0 'release)
    (atomic-fxbox-set! (live-decision-head-runtime-last-total-us-box rt) dt-us 'release)
    (atomic-fxbox-fetch-add! (live-decision-head-runtime-total-us-sum-box rt) dt-us 'acquire-release)
    (void)))

(def (decision-head-runtime-record-slow-eval! (rt : live-decision-head-runtime)
                                              (head-ms : :flonum)
                                              (tot-ms : :flonum))
  (let ((head-us (%ms->us-fx head-ms))
        (tot-us  (%ms->us-fx tot-ms)))
    (atomic-fxbox-fetch-add! (live-decision-head-runtime-req-count-box rt) 1 'acquire-release)
    (atomic-fxbox-set! (live-decision-head-runtime-last-head-us-box rt) head-us 'release)
    (atomic-fxbox-set! (live-decision-head-runtime-last-total-us-box rt) tot-us 'release)
    (atomic-fxbox-fetch-add! (live-decision-head-runtime-total-us-sum-box rt) tot-us 'acquire-release)
    (void)))

(def (decision-head-runtime-record-rejection! (rt : live-decision-head-runtime)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (live-decision-head-runtime-rejected-count-box rt) 1 'acquire-release) 1))

(def (decision-head-runtime-record-escalation! (rt : live-decision-head-runtime)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (live-decision-head-runtime-escalated-count-box rt) 1 'acquire-release) 1))

(def (decision-head-runtime-record-chat-slice! (rt : live-decision-head-runtime)
                                               (slice-us : :fixnum)
                                               (yielded? : :boolean))
  (atomic-fxbox-set! (live-decision-head-runtime-last-chat-slice-us-box rt) slice-us 'release)
  (when yielded?
    (atomic-fxbox-fetch-add! (live-decision-head-runtime-vsync-slice-yields-box rt) 1 'acquire-release))
  (void))

;; Lock-free atomic singleton runtime & optional `MemoryFloorGovernor` binding (zero unlocked boxes).
(def %default-dh-runtime-box (make-atomic-box #f))
(def %dh-floor-gov-box       (make-atomic-box #f))

(def (default-live-decision-head-runtime)
  (atomic-box-ref %default-dh-runtime-box 'acquire))

(def (set-default-live-decision-head-runtime! rt)
  (atomic-box-set! %default-dh-runtime-box rt 'release)
  (void))

;; Single-authority atomic binding shared by DecisionHead & Causal-IR GPU gates.
(def (decision-head-runtime-attach-floor-governor! fg (model-id : :symbol := 'aux-decision)) => :void
  (let ((b (if (substrate-floor-gov? fg) (cons fg model-id) #f)))
    (atomic-box-set! %dh-floor-gov-box b 'release)
    (substrate-floor-bind-aux-track! (and b fg) model-id))
  (void))

(def (decision-head-runtime-floor-governor-binding)
  (or (atomic-box-ref %dh-floor-gov-box 'acquire)
      (substrate-floor-aux-track-binding)))

;; Mount any model directory's `DecisionHeadProfile.` onto Apple Silicon Metal UMA.
(def (open-live-decision-head-runtime (model-dir : :string)
                                      (head-opt #f)
                                      (dtype-req : :string := "q4_0")
                                      (max-seq : :fixnum := 4096)
                                      (gdn-slots : :fixnum := 12)
                                      (max-sessions : :fixnum := +dh-default-max-sessions+)
                                      (gguf-override #f)
                                      (tok-override #f)
                                      (backend-profile #f))
  (let ((head (if (decision-head? head-opt) head-opt (decision-head-load-dir model-dir))))
    (if (not (decision-head? head))
      #f
      (let-values (((disc-gguf disc-tok) (discover-decision-head-gguf-and-tok model-dir dtype-req)))
        (let ((gguf (or gguf-override disc-gguf))
              (tokp (or tok-override disc-tok)))
          (if (not (and (string? gguf) (host-storage-file-exists? gguf)))
            #f
            (let* ((sess  (open-model-session gguf max-seq tokp))
                   (_pool (model-session-attach-gdn-pool! sess (fxmax 4 (fxmin 32 gdn-slots))))
                   (mnt   (decision-head-mount-backend! head sess backend-profile))
                   (mname (path-strip-directory (%strip-slash model-dir)))
                   (mu    (make-completion-fifo-gate 'kont-live-dh-rt))
                   (dc    (epistemic-decision-collapse-create))
                   (obsid (gensym 'live-dh-obs))
                   (init-proj (active-serve-fact-projection-mode 'dfa-constrained))
                   (init-thk  (and (active-serve-enable-thinking? #t) #t))
                   (rt    (make-live-decision-head-runtime
                            model-dir mname head sess mnt mu
                            (fxmax 1 (fxmin (profile-max-sessions 'generic) max-sessions))
                            (make-hash-table) '()
                            (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                            (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                            (make-atomic-fxbox 0)
                            dc
                            (make-atomic-fxbox
                              (decision-head-runtime-policy-state-encode init-proj init-thk))
                            obsid (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                            0 0 (make-atomic-fxbox 0)
                            (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
              (%dh-hib-register! rt gguf tokp max-seq (fxmax 4 (fxmin 32 gdn-slots)) backend-profile)
              (decision-collapse-attach-bridge-observer!
                obsid mu dc
                (lambda () (live-decision-head-runtime-closed? rt))
                (lambda (op)
                  (when (eq? op 'retract)
                    (atomic-fxbox-fetch-add!
                      (live-decision-head-runtime-cross-plane-retracts-box rt) 1 'acquire-release))))
              rt)))))))

;; Physical UMA hibernation releasing Metal GGUF session & GDN pool while
;; preserving L0 zero-GPU collapse slab, PackStore state, and telemetry.
(def (live-decision-head-runtime-hibernate! rt) => :boolean
  (if (or (not (live-decision-head-runtime? rt))
          (live-decision-head-runtime-closed? rt))
    #f
    (:- (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
          (cond
            ((live-decision-head-runtime-closed? rt) #f)
            ((live-decision-head-runtime-hibernated? rt) #t)
            (else
             (let ((ht (live-decision-head-runtime-session-caches rt)))
               (hash-for-each
                 (lambda (_k c)
                   (%run-isolated! (lambda () (decision-head-prefix-cache-release! c))))
                 ht)
               (hash-clear! ht))
             (set! (live-decision-head-runtime-session-order rt) '())
             (let ((sess (live-decision-head-runtime-sess rt)))
               (when sess
                 (%run-isolated!
                   (lambda ()
                     (let ((pool (model-session-gdn-pool sess)))
                       (when pool (gdn-pool-drain-tickets! pool)))))
                 (%run-isolated! (lambda () (causal-ir-shutdown-runtime! rt sess)))
                 (%run-isolated! (lambda () (model-session-close! sess)))
                 (set! (live-decision-head-runtime-sess rt) #f)))
             (let ((hs (or (%dh-hib-state-for rt)
                           (begin (%dh-hib-register! rt #f #f 4096 12 #f)
                                  (%dh-hib-state-for rt)))))
               (atomic-fxbox-set! (%dh-hib-state-hibernated-box hs) 1 'release))
             #t)))
        :boolean)))

;; Physical Metal rehydration invoked ONLY under `MemoryFloorGovernor`
;; nominal-pressure two-phase grant. Fails closed without mutating state on error.
(def (live-decision-head-runtime-rehydrate! rt) => :boolean
  (if (or (not (live-decision-head-runtime? rt))
          (live-decision-head-runtime-closed? rt))
    #f
    (:- (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
          (cond
            ((live-decision-head-runtime-closed? rt) #f)
            ((not (live-decision-head-runtime-hibernated? rt))
             (if (live-decision-head-runtime-sess rt) #t #f))
            (else
             (let* ((hs   (%dh-hib-state-for rt))
                    (gguf (and hs (%dh-hib-state-gguf-path hs))))
               (if (not (and (string? gguf) (host-storage-file-exists? gguf)))
                 #f
                 ;; Close newly opened Metal session if pool/backend mount throws!
                 (let ((opened-sess #f))
                   (with-catch
                     (lambda (_e)
                       (when opened-sess
                         (%run-isolated! (lambda () (model-session-close! opened-sess))))
                       #f)
                     (lambda ()
                       (let ((sess (open-model-session gguf
                                     (%dh-hib-state-max-seq hs)
                                     (%dh-hib-state-tok-path hs))))
                         (set! opened-sess sess)
                         (model-session-attach-gdn-pool! sess (%dh-hib-state-gdn-slots hs))
                         (let ((mnt (decision-head-mount-backend!
                                      (live-decision-head-runtime-head rt)
                                      sess
                                      (%dh-hib-state-backend-profile hs))))
                           (set! (live-decision-head-runtime-sess rt) sess)
                           (set! (live-decision-head-runtime-device-mount rt) mnt)
                           (atomic-fxbox-fetch-add!
                             (live-decision-head-runtime-weight-reloads-box rt) 1 'acquire-release)
                           (atomic-fxbox-set! (%dh-hib-state-hibernated-box hs) 0 'release)
                           #t))))))))))
        :boolean)))

;; Exact-once, fault-isolated teardown under native `:std/sync/mutex-guard`.
;; Sets atomic `closed-box` immediately so in-flight chat slices and lock-free
;; fast-path lookups observe closure, then drains every resource under `rt.mu`.
(def (live-decision-head-runtime-shutdown! rt)
  (when (live-decision-head-runtime? rt)
    (let ((prev (atomic-fxbox-compare-and-swap!
                  (live-decision-head-runtime-closed-box rt) 0 1 'acquire-release)))
      (when (fx= prev 0)
        (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
          (%run-isolated!
            (lambda ()
              (decision-collapse-detach-bridge-observer!
                (live-decision-head-runtime-observer-id rt))))
          (let ((ht (live-decision-head-runtime-session-caches rt)))
            (hash-for-each
              (lambda (_k c)
                (%run-isolated! (lambda () (decision-head-prefix-cache-release! c))))
              ht)
            (hash-clear! ht))
          (set! (live-decision-head-runtime-session-order rt) '())
          (let ((sess (live-decision-head-runtime-sess rt)))
            (when sess
              (%run-isolated!
                (lambda ()
                  (let ((pool (model-session-gdn-pool sess)))
                    (when pool (gdn-pool-drain-tickets! pool)))))
              (%run-isolated! (lambda () (model-session-close! sess)))
              (set! (live-decision-head-runtime-sess rt) #f))
            ;; Unconditionally reclaim ALL subsystems even when hibernated (`sess == #f`)!
            (%run-isolated!
              (lambda ()
                (let ((dc (live-decision-head-runtime-collapse-slab rt)))
                  (when (epistemic-decision-collapse? dc)
                    (epistemic-decision-collapse-reset! dc)))))
            (%run-isolated! (lambda () (causal-ir-shutdown-runtime! rt sess)))
            (%run-isolated! (lambda () (delc-session-reset! rt)))
            (%run-isolated! (lambda () (epistemic-backbone-reset! rt)))
            (%run-isolated! (lambda () (%dh-hib-remove! rt))))))))
  (void))

(def (%rt-aggregate-prefix-stats (rt : live-decision-head-runtime))
  (let ((hits 0) (promos 0) (saved 0))
    (hash-for-each
      (lambda (_k c)
        (let ((st (decision-head-prefix-cache-stats c)))
          (set! hits   (fx+ hits   (cdr (assq 'hits st))))
          (set! promos (fx+ promos (cdr (assq 'promotions st))))
          (set! saved  (fx+ saved  (cdr (assq 'tokens-saved st))))))
      (live-decision-head-runtime-session-caches rt))
    (values hits promos saved)))

(def (live-decision-head-runtime-telemetry rt)
  (if (not (live-decision-head-runtime? rt))
    (hash ("mounted" #f))
    (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
      (let* ((head   (live-decision-head-runtime-head rt))
             (sess   (live-decision-head-runtime-sess rt))
             (closed (live-decision-head-runtime-closed? rt))
             (info   (decision-head-info head))
             (hstats (decision-head-handoff-stats))
             (gstats (and (not closed) sess (gdn-pool-stats (model-session-gdn-pool sess))))
             (reqs   (live-decision-head-runtime-req-count rt))
             (ctel   (let ((dc (live-decision-head-runtime-collapse-slab rt)))
                       (and (epistemic-decision-collapse? dc)
                            (epistemic-decision-collapse-telemetry dc))))
             (ct-ref (lambda (k d) (if ctel (let ((p (assq k ctel))) (if p (cdr p) d)) d))))
        (let-values (((phits ppromos psaved) (%rt-aggregate-prefix-stats rt)))
          (hash ("mounted" (not closed))
                ("hibernated" (live-decision-head-runtime-hibernated? rt))
                ("floor_governor_bound" (if (decision-head-runtime-floor-governor-binding) #t #f))
                ("head_kind" (symbol->string (cdr (assq 'head-kind info))))
                ("head_profile_id" (symbol->string (cdr (assq 'head-profile-id info))))
                ("backend" (symbol->string (cdr (assq 'backend info))))
                ("device_mounted" (cdr (assq 'device-mounted? info)))
                ("input_dim" (cdr (assq 'input-dim info)))
                ("set_dim" (cdr (assq 'set-dim info)))
                ("set_layers" (cdr (assq 'set-layers info)))
                ("requests_served" reqs)
                ("rejected_bad_requests" (live-decision-head-runtime-rejected-count rt))
                ("active_sessions" (length (live-decision-head-runtime-session-order rt)))
                ("max_sessions" (live-decision-head-runtime-max-sessions rt))
                ("evicted_sessions" (live-decision-head-runtime-evicted-count rt))
                ("prefix_hits" phits) ("prefix_promotions" ppromos) ("prefix_tokens_saved" psaved)
                ("zero_copy_handoffs" (cdr (assq 'zero-copy-handoffs hstats)))
                ("async_handoffs" (cdr (assq 'async-handoffs hstats)))
                ("host_roundtrips" (cdr (assq 'host-roundtrips hstats)))
                ("lmhead_calls" (cdr (assq 'lmhead-vocab-calls hstats)))
                ("opt_lcp_toks_saved" (cdr (assq 'opt-lcp-toks-saved hstats)))
                ("live_gdn_slots" (if gstats (cdr (assq 'active-slots gstats)) 0))
                ("live_slot_overwrites" (if gstats (cdr (assq 'live-slot-overwrites gstats)) 0))
                ("async_restores" (if gstats (cdr (assq 'async-restores gstats)) 0))
                ("async_blits" (if gstats (cdr (assq 'async-blits gstats)) 0))
                ("l0_decision_hits" (ct-ref 'fast-hits 0))
                ("l0_decision_misses" (ct-ref 'fast-misses 0))
                ("l1_metal_evals" (ct-ref 'metal-evals 0))
                ("l1_auto_seals" (ct-ref 'auto-seals 0))
                ("l2_escalations" (ct-ref 'escalations 0))
                ("l2_auto_escalated" (live-decision-head-runtime-l2-auto-escalated-count rt))
                ("cross_plane_retracts" (live-decision-head-runtime-cross-plane-retracts rt))
                ("packstore_hydrated_entries" (live-decision-head-runtime-packstore-hydrated-entries rt))
                ("packstore_last_gen" (live-decision-head-runtime-packstore-last-gen rt))
                ("surgical_retractions" (ct-ref 'surgical-retracts 0))
                ("cone_blocks" (ct-ref 'cone-blocks 0))
                ("policy_blocks" (ct-ref 'policy-blocks 0))
                ("world_epoch" (ct-ref 'world-epoch 1))
                ("policy_epoch" (ct-ref 'policy-epoch 1))
                ("stale_serves" (ct-ref 'stale-serves 0))
                ("fact_projection_mode" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)))
                ("enable_thinking_default" (active-serve-enable-thinking? #t))
                ("weight_reloads" (live-decision-head-runtime-weight-reloads rt))
                ("last_head_gpu_ms" (live-decision-head-runtime-last-head-ms rt))
                ("last_total_ms" (live-decision-head-runtime-last-total-ms rt))
                ("avg_total_ms" (if (fx> reqs 0) (/ (live-decision-head-runtime-total-ms-sum rt) reqs) 0.0))
                ("vsync_chat_slice_yields" (live-decision-head-runtime-vsync-slice-yields rt))
                ("last_chat_slice_us" (live-decision-head-runtime-last-chat-slice-us rt))))))))

;; When `floor-gov` + `model-spec` are supplied, strictly admit through
;; `MemoryFloorGovernor` BEFORE opening the Metal GGUF session, roll back lease on open
;; failure, and bind real physical `hibernate!` / `rehydrate!` actuators on success.
(def (install-live-decision-head-runtime! (model-dir : :string)
                                          head-opt
                                          (dtype-req : :string := "q4_0")
                                          (max-seq : :fixnum := 4096)
                                          floor-gov: (fg #f)
                                          model-spec: (mspec #f))
  (let* ((guarded? (and (substrate-floor-gov? fg) (substrate-floor-model-spec? mspec)))
         (mid      (and guarded? (substrate-floor-model-spec-id mspec)))
         (verdict  (and guarded? (substrate-floor-admit-model! fg mspec))))
    (if (and guarded? (not (substrate-floor-verdict-admitted? verdict)))
      (begin
        (set-default-live-decision-head-runtime! #f)
        (register-decision-head-telemetry-provider!
          (lambda () (live-decision-head-runtime-telemetry (default-live-decision-head-runtime))))
        #f)
      (let ((rt (with-catch
                  (lambda (e) (display-exception e (host-console-error-port)) #f)
                  (lambda () (open-live-decision-head-runtime model-dir head-opt dtype-req max-seq)))))
        (cond
          ((live-decision-head-runtime? rt)
           (when guarded?
             (substrate-floor-register-model-actuator!
               fg mid
               hibernate-fn: (lambda () (live-decision-head-runtime-hibernate! rt))
               rehydrate-fn: (lambda () (live-decision-head-runtime-rehydrate! rt)))
             (decision-head-runtime-attach-floor-governor! fg mid))
           (set-default-live-decision-head-runtime! rt)
           (register-decision-head-telemetry-provider!
             (lambda () (live-decision-head-runtime-telemetry (default-live-decision-head-runtime))))
           rt)
          (else
           (when guarded?
             (substrate-floor-release-model! fg mid))
           (set-default-live-decision-head-runtime! #f)
           (register-decision-head-telemetry-provider!
             (lambda () (live-decision-head-runtime-telemetry (default-live-decision-head-runtime))))
           #f))))))

(def (shutdown-live-decision-head-runtime!)
  (let ((rt (default-live-decision-head-runtime)))
    (when (live-decision-head-runtime? rt)
      (live-decision-head-runtime-shutdown! rt)
      (set-default-live-decision-head-runtime! #f))
    (void)))

;; Closed-guarded surgical bi-temporal fact operations on the lock-free slab.
(def (live-decision-head-retract-facts! (rt : live-decision-head-runtime)
                                        (fact-labels : :list))
  (if (live-decision-head-runtime-closed? rt)
    0
    (let* ((dc   (live-decision-head-runtime-collapse-slab rt))
           (mask (decision-collapse-fact-labels->cone-mask fact-labels)))
      (epistemic-decision-collapse-retract-facts! dc mask))))

(def (live-decision-head-reverify-facts! (rt : live-decision-head-runtime)
                                         (fact-labels : :list)
                                         (mutated? : :boolean := #f))
  (if (live-decision-head-runtime-closed? rt)
    0
    (let* ((dc   (live-decision-head-runtime-collapse-slab rt))
           (mask (decision-collapse-fact-labels->cone-mask fact-labels)))
      (epistemic-decision-collapse-reverify-facts! dc mask mutated?))))

(def (live-decision-head-commit-fact-change! (rt : live-decision-head-runtime)
                                             (fact-labels : :list))
  (if (live-decision-head-runtime-closed? rt)
    0
    (epistemic-decision-collapse-commit-fact-change!
      (live-decision-head-runtime-collapse-slab rt)
      (decision-collapse-fact-labels->cone-mask fact-labels))))

;; Closed-guarded alternating A/B PackStore commit & hydration under owned mutex.
(def (live-decision-head-persist-l0! (rt : live-decision-head-runtime) (store-dir : :string))
  (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
    (when (live-decision-head-runtime-closed? rt)
      (error "live-decision-head-persist-l0!: runtime is shut down"))
    (let* ((dc    (live-decision-head-runtime-collapse-slab rt))
           (hkind (symbol->string (cdr (assq 'head-kind (decision-head-info (live-decision-head-runtime-head rt))))))
           (res   (decision-collapse-persist-l0-packstore! store-dir dc (live-decision-head-runtime-model-name rt) hkind)))
      (when (decision-packstore-commit-receipt-ok? res)
        (set! (live-decision-head-runtime-packstore-last-gen rt) (decision-packstore-commit-receipt-generation res)))
      res)))

(def (live-decision-head-hydrate-l0! (rt : live-decision-head-runtime) (store-dir : :string))
  (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
    (when (live-decision-head-runtime-closed? rt)
      (error "live-decision-head-hydrate-l0!: runtime is shut down"))
    (let* ((dc    (live-decision-head-runtime-collapse-slab rt))
           (hkind (symbol->string (cdr (assq 'head-kind (decision-head-info (live-decision-head-runtime-head rt))))))
           (res   (decision-collapse-hydrate-l0-packstore! store-dir dc (live-decision-head-runtime-model-name rt) hkind)))
      (when (decision-packstore-hydrate-receipt-ok? res)
        (set! (live-decision-head-runtime-packstore-hydrated-entries rt) (decision-packstore-hydrate-receipt-hydrated-count res))
        (set! (live-decision-head-runtime-packstore-last-gen rt) (decision-packstore-hydrate-receipt-generation res)))
      res)))

;; Caller must hold `rt.mu`. Bounded LRU per-session prefix cache maintaining
;; exact `length(order) == hash-length(table) <= max-sessions` bijection.
;; Fails closed (`#f`) if runtime is closed or hibernated (`sess == #f`)!
(def (decision-head-runtime-acquire-session-cache-locked! (rt : live-decision-head-runtime)
                                                          (sid : :string)
                                                          (reset? : :boolean))
  (let ((sess (live-decision-head-runtime-sess rt)))
    (if (or (live-decision-head-runtime-closed? rt) (not sess))
      #f
      (let* ((ht    (live-decision-head-runtime-session-caches rt))
             (ord   (live-decision-head-runtime-session-order rt))
             (cap   (live-decision-head-runtime-max-sessions rt))
             (exist (hash-get ht sid)))
        (cond
         (exist
          (when reset? (decision-head-prefix-cache-release! exist))
          (set! (live-decision-head-runtime-session-order rt)
                (cons sid (filter (lambda (x) (not (string=? x sid))) ord)))
          exist)
         (else
          (when (and (fx>= (length ord) cap) (pair? ord))
            (let* ((rev (reverse ord))
                   (victim (car rev))
                   (kept (reverse (cdr rev)))
                   (vc (hash-get ht victim)))
              (when vc
                (%run-isolated! (lambda () (decision-head-prefix-cache-release! vc)))
                (hash-remove! ht victim))
              (set! (live-decision-head-runtime-session-order rt) kept)
              (atomic-fxbox-fetch-add!
                (live-decision-head-runtime-evicted-count-box rt) 1 'acquire-release)))
          (let ((nc (decision-head-prefix-cache-new sess)))
            (hash-put! ht sid nc)
            (set! (live-decision-head-runtime-session-order rt)
                  (cons sid (live-decision-head-runtime-session-order rt)))
            nc)))))))
