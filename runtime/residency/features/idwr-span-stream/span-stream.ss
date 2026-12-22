;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/span-stream
;;; Feature:   Worker-side Span-First `'fast-abort` Continuation Streaming,
;;;            Zero-Reset Live-Cursor LCP KV+GDN Prefix Reuse, and Deadlock-Free
;;;            Adaptive Residency Circuit-Breaker Eviction for `full-rt-rpc`.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/interface :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor start-span-kernel-supervisor! stop-span-kernel-supervisor!)
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/turn-exec span-kernel-supervisor? execute-span-turn-actor! make-span-turn-request)
        (only-in :clan/poo/object .call .@) :tao3k/kontinuum/std/algorithms/suffix-automaton
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle +dyadic-prefill-max-chunk+ full-rt-select-prefix-reuse-strategy full-rt-compute-async-prefetch-budget-mb)
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy breaker-open-should-refresh-host-telemetry?)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy trace-jit-slot-scope-valid?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy chat-context-multiturn-kv-reuse-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy wave-gov-snapshot-kv-coherent?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence live-prefill-gqa-anchor-split-needed? live-prefill-effective-chunk-cap)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-gg-batch-cap)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy
                 shannon-bpat-inram-prefill-chunk-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 current-structural-turn-envelope
                 ics-resolved-turn-envelope?
                 ics-resolved-turn-envelope-has-org-structure?
                 ics-resolved-turn-envelope-has-org-c4-layers?
                 ics-resolved-turn-envelope-verify-track
                 ics-resolved-turn-envelope-org-spine-spans
                 ics-resolved-turn-envelope-tenant-tag
                 ics-resolved-turn-envelope-anchor-digest
                 ics-build-structural-turn-envelope)
        "weight-wiring-scheduler.ss" "../idwr-tape-prewarm/tape-prewarm.ss" "../idwr-natural-fork/natural-fork.ss" "spine-slab-ledger.ss" "structural-kv-trigger.ss" "org-layer-slab-actuator.ss" "../idwr-context-folding/context-folding.ss"
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 trace-jit-wave-bridge? create-trace-jit-wave-bridge trace-jit-bridge-set-eos-ids!)
        :tao3k/kontinuum/models/mtl-graph/registry :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-free-owned! c4-rewriter-stack-active-certified-super32 rewriter-stack-upgrade-deferred-arena!)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-acknowledge-prefix-rewind!)
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/serving-convergence-coordinator
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-file-exists? host-storage-file-size)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current host-thread-join! host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update! atomic-fxbox-update! atomic-fxbox-try-transition!))

(export
  (struct-out full-rt-worker-ctx) make-full-rt-worker-state full-rt-worker-active? full-rt-worker-close!
  full-rt-worker-evict-prefix-cache! full-rt-worker-prefix-stats full-rt-worker-release-prefix-locked!
  full-rt-worker-drain-evict-locked! full-rt-select-prefix-reuse-strategy full-rt-worker-begin-chat-lcp-locked!
  full-rt-worker-sync-spine-anchors-locked! full-rt-worker-invalidate-trace-jit-locked!
  full-rt-worker-ensure-trace-jit-locked! full-rt-worker-cancel-and-drain-prefetch-locked!
  full-rt-worker-spawn-weight-wiring-locked! full-rt-worker-resume-weight-wiring-locked!
  full-rt-worker-wiring-stats full-rt-worker-upgrade-arena-locked! full-rt-worker-run-span-first-stream!
  current-preencoded-prompt-cache
  full-rt-span-cleanup-fault-count reset-full-rt-span-cleanup-fault-count!)

;; Optional single-turn pre-encoded prompt handoff (`prompt_encode_cache_halves_unfolded_tokenization`):
;; carries `(vector turns-str think? pids)` from `idwr-context-folding` into `begin-chat-lcp-locked!`
;; so unfolded turns encode the prompt ONCE instead of twice with bit-exact identical token IDs.
(def current-preencoded-prompt-cache (make-parameter #f))

;; ============================================================================
;; 1. Single-Authority Worker Context & Zero-Reset LCP KV+GDN Prefix Reuse
;; ============================================================================

(def %full-rt-hook-seq-b (make-atomic-fxbox 0))
(def %full-rt-span-cleanup-faults (make-atomic-fxbox 0))
(def (full-rt-span-cleanup-fault-count) => :fixnum (atomic-fxbox-ref %full-rt-span-cleanup-faults (memory-order acquire)))
(def (reset-full-rt-span-cleanup-fault-count!) => :void (atomic-fxbox-set! %full-rt-span-cleanup-faults 0 (memory-order release)) (void))

(def (%full-rt-span-cleanup-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %full-rt-span-cleanup-faults 1 (memory-order acquire-release))
      (display (string-append "[full-rt-span-bridge] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port)) (void))
    (lambda () (thunk) (void))))

(defstruct full-rt-worker-ctx
  (rt (active-slot : :fixnum) backend span-sup (mu : AtomicBox) (mu-owner : AtomicBox)
   (live-kv-rev : :list) (live-kv-len : :fixnum) (last-clean-pf-len : :fixnum)
   (prefix-slot-id : :fixnum) (prefix-slot-epoch : :fixnum) (prefix-pf-toks : :list)
   (mt-slot-id : :fixnum) (mt-slot-epoch : :fixnum) (mt-pf-toks : :list)
   (sys-slot-id : :fixnum) (sys-slot-epoch : :fixnum) (sys-pf-toks : :list)
   (eph-tail-nt : :fixnum) (eph-tail-th : :fixnum)
   (prefix-hits : :fixnum) (prefix-saved : :fixnum) (prefix-evictions : :fixnum) (prefix-evict-ack : :fixnum)
   prefix-evict-req-b (evict-hook-id : :symbol) evict-cb-box conv-coord c4-stack trace-jit
   (trace-jit-slot : :fixnum) (trace-jit-vocab : :fixnum)
   wiring actuator mimo-gdn-pool spine-slab-ledger emmu-org-gql structural-kv)
  final: #t)

(def (make-full-rt-worker-state)
  (let ((hid (string->symbol
               (string-append "idwr-prefix-"
                              (number->string
                                (atomic-fxbox-fetch-add! %full-rt-hook-seq-b 1 (memory-order relaxed)))))))
    (make-full-rt-worker-ctx
      #f 0 #f #f (make-completion-fifo-gate 'full-rt-worker-ctx) (make-atomic-box #f)
      '() 0 0 -1 0 '() -1 0 '() -1 0 '() -1 -1 0 0 0 0 (make-atomic-fxbox 0) hid
      (make-atomic-box #f) (make-serving-convergence-coordinator) #f #f 0 0
      (create-weight-wiring-state) #f #f (create-slot-spine-slab-ledger 16) (create-slot-emmu-org-gql-state)
      (create-structural-kv-pool))))

(def (full-rt-worker-active? st)
  (and (full-rt-worker-ctx? st) (not (not (full-rt-worker-ctx-rt st)))))

(def (%frt-lcp-len (a : :list) (b : :list) (lim : :fixnum)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum))
    => :fixnum
    (if (or (fx>= k lim) (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%frt-take-rev (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '() :- :list))
    => :list
    (if (or (fx<= n 0) (null? cur)) acc (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%frt-prefix? (pref : :list) (xs : :list)) => :boolean
  (let lp ((a pref) (b xs))
    => :boolean
    (cond ((null? a) #t) ((null? b) #f)
          ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (lp (cdr a) (cdr b)))
          (else #f))))

(def (%frt-system-prefix-len rt (turns-str : :string) (think? : :boolean) (pids : :list) (n-pids : :fixnum)) => :fixnum
  (let ((n (string-length turns-str)))
    (if (or (fx< n 12) (not (string=? (substring turns-str 0 8) "\x01;system\x02;")))
      0
      (let find-next ((i 8 :- :fixnum))
        (cond
          ((fx>= i n) 0)
          ((char=? (string-ref turns-str i) (integer->char 1))
           (let ((spids (model-session-encode-chat-tokens rt (substring turns-str 0 i) think?)))
             (if (list? spids) (%frt-lcp-len spids pids (fxmax 0 (fx- n-pids 1))) 0)))
          (else (find-next (fx+ i 1))))))))

(def (full-rt-worker-release-prefix-locked! (st : full-rt-worker-ctx) (count-evict? : :boolean) (keep-sys? : :boolean := #f)) => :boolean
  (let* ((sid  (full-rt-worker-ctx-prefix-slot-id st))
         (msid (full-rt-worker-ctx-mt-slot-id st))
         (ssid (if keep-sys? -1 (full-rt-worker-ctx-sys-slot-id st)))
         (had? (or (fx>= sid 0) (fx>= msid 0) (fx>= ssid 0) (fx> (full-rt-worker-ctx-live-kv-len st) 0))))
    (when (full-rt-worker-ctx-rt st)
      (let ((pool (model-session-gdn-pool (full-rt-worker-ctx-rt st))))
        (when (fx>= sid 0) (%full-rt-span-cleanup-step! "gdn-release-prefix" (lambda () (gdn-pool-release-slot! pool sid))))
        (when (fx>= msid 0) (%full-rt-span-cleanup-step! "gdn-release-mt" (lambda () (gdn-pool-release-slot! pool msid))))
        (when (fx>= ssid 0) (%full-rt-span-cleanup-step! "gdn-release-sys" (lambda () (gdn-pool-release-slot! pool ssid))))))
    (set! (full-rt-worker-ctx-prefix-slot-id st) -1)
    (set! (full-rt-worker-ctx-prefix-pf-toks st) '())
    (set! (full-rt-worker-ctx-mt-slot-id st) -1)
    (set! (full-rt-worker-ctx-mt-pf-toks st) '())
    (unless keep-sys?
      (set! (full-rt-worker-ctx-sys-slot-id st) -1)
      (set! (full-rt-worker-ctx-sys-pf-toks st) '()))
    (when (not count-evict?)
      (set! (full-rt-worker-ctx-eph-tail-nt st) -1)
      (set! (full-rt-worker-ctx-eph-tail-th st) -1))
    (when count-evict?
      (slot-spine-slab-ledger-clear! (full-rt-worker-ctx-spine-slab-ledger st))
      (structural-kv-pool-clear!
        (full-rt-worker-ctx-structural-kv st)
        (and (full-rt-worker-ctx-rt st) (model-session-graph (full-rt-worker-ctx-rt st))))
      (set! (full-rt-worker-ctx-live-kv-rev st) '())
      (set! (full-rt-worker-ctx-live-kv-len st) 0)
      (set! (full-rt-worker-ctx-last-clean-pf-len st) 0)
      (when (full-rt-worker-ctx-rt st)
        (%full-rt-span-cleanup-step! "session-reset" (lambda () (model-session-reset! (full-rt-worker-ctx-rt st))))))
    (when (and had? count-evict?)
      (set! (full-rt-worker-ctx-prefix-evictions st)
            (fx+ (full-rt-worker-ctx-prefix-evictions st) 1)))
    had?))

(def (full-rt-worker-drain-evict-locked! (st : full-rt-worker-ctx)) => :void
  (let ((req (:- (atomic-fxbox-ref (full-rt-worker-ctx-prefix-evict-req-b st) (memory-order acquire)) :fixnum)))
    (when (not (fx= req (full-rt-worker-ctx-prefix-evict-ack st)))
      (set! (full-rt-worker-ctx-prefix-evict-ack st) req)
      (.call (full-rt-worker-ctx-conv-coord st) .ack-evict! req)
      (full-rt-worker-release-prefix-locked! st #t)))
  (void))

;; ABBA-free physical prefix-cache eviction.
;; When `nonblocking?` is `#t` (used by circuit-breaker `on-trip` hooks running
;; inside `cb.mu`), performs pure lock-free atomic latch + 0-byte Shadow-DRAM
;; preservation WITHOUT ever acquiring `w.mu` (eliminating `cb.mu -> w.mu` cycle).
(defrules %with-frt-gate ()
  ((_ w body ...)
   (let ((__w w))
     (with-completion-fifo-gate (full-rt-worker-ctx-mu __w)
       (dynamic-wind
         (lambda () (atomic-box-set! (full-rt-worker-ctx-mu-owner __w) (host-thread-current) (memory-order release)))
         (lambda () body ...)
         (lambda () (atomic-box-set! (full-rt-worker-ctx-mu-owner __w) #f (memory-order release))))))))

(def (full-rt-worker-evict-prefix-cache! (st : full-rt-worker-ctx) (nonblocking? : :boolean := #f)) => :boolean
  (using (w st :- full-rt-worker-ctx)
    (.call w.conv-coord .latch-breaker-evict!)
    (atomic-fxbox-fetch-add! w.prefix-evict-req-b 1 (memory-order acquire-release))
    (if (or nonblocking? (eq? (atomic-box-ref w.mu-owner (memory-order acquire)) (host-thread-current)))
      #t
      (:- (%with-frt-gate w
            (let ((had? (or (fx>= w.prefix-slot-id 0) (fx>= w.mt-slot-id 0) (fx> w.live-kv-len 0))))
              (full-rt-worker-drain-evict-locked! w)
              had?))
          :boolean))))

(def (full-rt-worker-prefix-stats (st : full-rt-worker-ctx)) => :list
  (using (w st :- full-rt-worker-ctx)
    (:- (%with-frt-gate w
          (full-rt-worker-drain-evict-locked! w)
          (let ((ctel (.call w.conv-coord .telemetry-snapshot)))
            `((cached?      . ,(or (fx>= w.prefix-slot-id 0) (fx>= w.mt-slot-id 0) (fx> w.live-kv-len 0)))
              (live-kv-len  . ,w.live-kv-len)
              (slot-id      . ,w.prefix-slot-id)
              (mt-slot-id   . ,w.mt-slot-id)
              (hits         . ,w.prefix-hits)
              (tokens-saved . ,w.prefix-saved)
              (evictions    . ,w.prefix-evictions)
              (shadow-anchor-present? . ,(cdr (assq 'shadow-anchor-present? ctel)))
              (shadow-demotions       . ,(cdr (assq 'shadow-demotions ctel)))
              (shadow-resumes         . ,(cdr (assq 'shadow-resumes ctel)))
              (demote-copy-bytes      . ,(cdr (assq 'demote-copy-bytes ctel)))
              (cleanup-faults         . ,(full-rt-span-cleanup-fault-count))
              (structural-kv          . ,(structural-kv-pool-stats w.structural-kv)))))
        :list)))

;; Atomic-box CAS breaker-hook registration. The hook invokes
;; `(full-rt-worker-evict-prefix-cache! w #t)` (pure lock-free latch), so
;; `cb.mu` never waits on `w.mu` and ABBA deadlock is impossible.
(def (%frt-sync-breaker-hook-locked! (w : full-rt-worker-ctx)) => :void
  (let* ((cur-cb (or (residency-wave-guard-circuit-breaker)
                     (residency-wave-guard-ensure-host-circuit-breaker! 60)))
         (cbox   (full-rt-worker-ctx-evict-cb-box w))
         (prev   (atomic-box-ref cbox (memory-order acquire))))
    (when (and (residency-circuit-breaker? cur-cb)
               (not (eq? cur-cb prev)))
      (when (eq? (atomic-box-compare-and-swap! cbox prev cur-cb (memory-order acquire-release)) prev)
        (when (residency-circuit-breaker? prev)
          (circuit-breaker-unregister-evict-hook!
            (:- prev residency-breaker)
            (full-rt-worker-ctx-evict-hook-id w)))
        (circuit-breaker-register-evict-hook!
          (:- cur-cb residency-breaker) (full-rt-worker-ctx-evict-hook-id w)
          (lambda () (full-rt-worker-evict-prefix-cache! w #t))))))
  (void))

(def (full-rt-worker-close! st)
  (when (full-rt-worker-ctx? st)
    (using (w st :- full-rt-worker-ctx)
      (let ((prev-cb (atomic-box-swap! w.evict-cb-box #f (memory-order acquire-release))))
        (when (residency-circuit-breaker? prev-cb)
          (circuit-breaker-unregister-evict-hook!
            (:- prev-cb residency-breaker) w.evict-hook-id)))
      (.call w.conv-coord .clear-shadow-anchor!)
      (%with-frt-gate w
        (full-rt-worker-cancel-and-drain-prefetch-locked! w)
        (full-rt-worker-release-prefix-locked! w #f)
        (set! w.live-kv-rev '())
        (set! w.live-kv-len 0)
        (set! w.last-clean-pf-len 0)
        (when w.span-sup
          (when (span-kernel-supervisor? w.span-sup)
            (%full-rt-span-cleanup-step! "stop-span-sup" (lambda () (stop-span-kernel-supervisor! w.span-sup))))
          (set! w.span-sup #f))
        (when (c4-rewriter-stack? w.c4-stack)
          (let ((tenc (and w.rt (make-metal-tape-encoder (model-session-graph w.rt)))))
            (%full-rt-span-cleanup-step! "free-c4-stack" (lambda () (c4-rewriter-stack-free-owned! w.c4-stack tenc))))
          (set! w.c4-stack #f))
        (slot-spine-slab-ledger-clear! w.spine-slab-ledger)
        (structural-kv-pool-close! w.structural-kv (and w.rt (model-session-graph w.rt)))
        (slot-emmu-org-gql-close! w.emmu-org-gql) (set! w.emmu-org-gql #f)
        (slot-natural-fork-release-pool! w.mimo-gdn-pool)
        (set! w.mimo-gdn-pool #f)
        (set! w.actuator #f)
        (when w.rt
          (%full-rt-span-cleanup-step! "close-session" (lambda () (model-session-close! w.rt)))
          (set! w.rt #f))
        (set! w.active-slot 0)
        (set! w.backend #f)))))

(def (%frt-ack-super32-rewind! (w : full-rt-worker-ctx) (res-len : :fixnum)) => :void
  (let* ((c4   (full-rt-worker-ctx-c4-stack w))
         (cs32 (and (c4-rewriter-stack? c4)
                    (c4-rewriter-stack-active-certified-super32 c4))))
    (when (certified-super32-bank? cs32)
      (certified-super32-bank-acknowledge-prefix-rewind! cs32 res-len)))
  (void))

;; Zero-reset LCP KV+GDN multi-turn chat prefill inside `ResidencyWaveGuard`.
;; Returns `(values total-prompt-toks saved-toks)` or `(values -99 0)` on breaker denial.
(def (%frt-prog-swa-ring-slack prog) => :fixnum
  (if (not prog)
    0
    (let ((nops (gpu-prog-op-count prog))
          (op   (make-u32vector 40 0))
          (min-s #x3FFFFFFF))
      (do ((i 0 (fx+ i 1))) ((fx>= i nops))
        (gpu-prog-read-op prog i op)
        (when (fx= (u32vector-ref op 0) +mg-op-gqa-attn+)
          (let ((kv-cap  (u32vector-ref op 28))
                (swa-win (u32vector-ref op 30)))
            (when (and (fx> kv-cap 0) (fx> swa-win 0))
              (set! min-s (fxmin min-s (fxmax 1 (fx- kv-cap swa-win))))))))
      (if (fx= min-s #x3FFFFFFF) 0 min-s))))

(def (full-rt-worker-begin-chat-lcp-locked! (w : full-rt-worker-ctx) (turns-str : :string))
  (full-rt-worker-drain-evict-locked! w)
  (let ((had-cb? (residency-circuit-breaker? (residency-wave-guard-circuit-breaker))))
    (%frt-sync-breaker-hook-locked! w)
    (let ((cb (residency-wave-guard-circuit-breaker)))
      (when (and had-cb?
                 (residency-circuit-breaker? cb)
                 (breaker-open-should-refresh-host-telemetry?
                   (circuit-breaker-state (:- cb residency-breaker))))
        (circuit-breaker-refresh-host-telemetry! (:- cb residency-breaker)))))
  (let ((budget (residency-wave-guard-snapshot-budget)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin (let ((cb (residency-wave-guard-circuit-breaker))) (display (list '[span-stream-deny] 'pres (residency-wave-budget-pressure budget) 'cb (and (residency-circuit-breaker? cb) (circuit-breaker-state (:- cb residency-breaker)))) (host-console-error-port)) (newline (host-console-error-port)) (force-output (host-console-error-port))) (values -99 0))
      (let* ((rt        (full-rt-worker-ctx-rt w))
             (prog      (model-session-graph rt))
             (think?    (and (current-enable-thinking?) #t))
             (pids      (let ((pc (current-preencoded-prompt-cache)))
                          (if (and (vector? pc) (fx= (vector-length pc) 3)
                                   (eq? (vector-ref pc 1) think?)
                                   (string? (vector-ref pc 0))
                                   (string=? (vector-ref pc 0) turns-str)
                                   (list? (vector-ref pc 2)))
                            (vector-ref pc 2)
                            (model-session-encode-chat-tokens rt turns-str think?))))
             (n-pids    (length pids))
             (eph-tail  (if think?
                          (let ((v (full-rt-worker-ctx-eph-tail-th w)))
                            (if (fx>= v 0) v
                              (let ((c (:- (model-session-ephemeral-tail-len rt #t) :fixnum)))
                                (set! (full-rt-worker-ctx-eph-tail-th w) c) c)))
                          (let ((v (full-rt-worker-ctx-eph-tail-nt w)))
                            (if (fx>= v 0) v
                              (let ((c (:- (model-session-ephemeral-tail-len rt #f) :fixnum)))
                                (set! (full-rt-worker-ctx-eph-tail-nt w) c) c)))))
             (has-rec?  (and (gpu-prog-has-recurrent? prog) #t))
             (new-anc   (if (live-prefill-gqa-anchor-split-needed? has-rec?)
                          (fxmax 0 (fxmin (fx- n-pids 1) (fx- n-pids eph-tail)))
                          (fxmax 0 (fx- n-pids 1))))
             (bp0       (residency-wave-budget-pressure budget))
             (pdrv-pf0  (pre-wired-expert-slab-driver-for-prog prog))
             (inram-pf? (and pdrv-pf0 (pre-wired-expert-slab-driver-inram-strided? pdrv-pf0)))
             ;; `SB-55b` (`RED-NEG-SB-65`): In-RAM strided recurrent GDN snapshots (~6 MiB) are admissible
             ;; at `pressure <= 'warn` and fail closed strictly at `'critical`, preventing Turn 2..1000 re-prefill.
             (nominal?  (or (eq? bp0 'nominal) (and inram-pf? (not (eq? bp0 'critical)))))
             (cur-pos   (:- (gpu-prog-pos prog) :fixnum))
             (live-ok?  (and (fx> (full-rt-worker-ctx-live-kv-len w) 0)
                             (fx= cur-pos (full-rt-worker-ctx-live-kv-len w))))
             (live-toks (if live-ok? (reverse (full-rt-worker-ctx-live-kv-rev w)) '()))
             (live-lcp  (if (and live-ok? (fx> n-pids 1))
                          (%frt-lcp-len live-toks pids (fx- n-pids 1))
                          0))
             (clen      (length (full-rt-worker-ctx-prefix-pf-toks w)))
             (mt-len    (length (full-rt-worker-ctx-mt-pf-toks w)))
             (sys-len   (length (full-rt-worker-ctx-sys-pf-toks w)))
             (sys-anc   (if (and has-rec? nominal?) (%frt-system-prefix-len rt turns-str think? pids n-pids) 0))
             (pf-ok?    (and (fx>= (full-rt-worker-ctx-prefix-slot-id w) 0)
                             (wave-gov-snapshot-kv-coherent? live-ok? live-lcp clen)
                             (%frt-prefix? (full-rt-worker-ctx-prefix-pf-toks w) pids)))
             (mt-ok?    (and (fx>= (full-rt-worker-ctx-mt-slot-id w) 0)
                             (wave-gov-snapshot-kv-coherent? live-ok? live-lcp mt-len)
                             (%frt-prefix? (full-rt-worker-ctx-mt-pf-toks w) pids)))
             (sys-ok?   (and has-rec? (fx>= (full-rt-worker-ctx-sys-slot-id w) 0) (fx> sys-len 0)
                             (%frt-prefix? (full-rt-worker-ctx-sys-pf-toks w) pids))))
        (let-values (((reuse-strat reuse-len)
                      (full-rt-select-prefix-reuse-strategy
                        n-pids clen (and pf-ok? (fx= clen (fx- n-pids 1))) pf-ok?
                        mt-len mt-ok? live-ok? (full-rt-worker-ctx-live-kv-len w) live-lcp has-rec?
                        swa-slack: (%frt-prog-swa-ring-slack prog))))
          (let* ((kv-reuse-ok? (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) n-pids (:- (gpu-prog-max-seq prog) :fixnum)))
                 (exact-sl? (and kv-reuse-ok? (eq? reuse-strat 'exact-slot))) (mt-sl? (and kv-reuse-ok? (eq? reuse-strat 'mt-slot)))
                 (live-ex?  (and kv-reuse-ok? (eq? reuse-strat 'live-exact))) (gqa-rw? (and kv-reuse-ok? (eq? reuse-strat 'gqa-rewind)))
                 (slot-ok?  (and kv-reuse-ok? (eq? reuse-strat 'prefix-slot))) (rl-slot (full-rt-worker-ctx-active-slot w))
                 (rl-ack    (full-rt-worker-ctx-prefix-evict-ack w))
                 (rl-evp?   (not (fx= (:- (atomic-fxbox-ref (full-rt-worker-ctx-prefix-evict-req-b w) (memory-order acquire)) :fixnum) rl-ack)))
                 (best-live (if (or (not kv-reuse-ok?) (eq? reuse-strat 'reset)) 0 (:- reuse-len :fixnum))) (wbox (make-atomic-box 0))
             (snap-sys!
                 (lambda ()
                   (when (and has-rec? nominal? (fx>= sys-anc 64) (fx< sys-anc n-pids)
                              (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) n-pids (:- (gpu-prog-max-seq prog) :fixnum)))
                     (let* ((pool    (model-session-gdn-pool rt))
                            (old-sys (full-rt-worker-ctx-sys-slot-id w))
                            (nep     (fx+ (full-rt-worker-ctx-sys-slot-epoch w) 1))
                            (nsid    (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                       (lambda ()
                                         (gdn-pool-alloc-and-snapshot-async!
                                           pool -1 nep (list-ref pids sys-anc))))))
                       (when (fx>= (:- nsid :fixnum) 0)
                         (when (fx>= old-sys 0)
                           (%full-rt-span-cleanup-step! "gdn-release-old-sys" (lambda () (gdn-pool-release-slot! pool old-sys))))
                         (set! (full-rt-worker-ctx-sys-slot-id w) (:- nsid :fixnum))
                         (set! (full-rt-worker-ctx-sys-slot-epoch w) nep)
                         (set! (full-rt-worker-ctx-sys-pf-toks w) (reverse (%frt-take-rev pids sys-anc))))))))
             (snap-mt!
                 (lambda ()
                   (when (and has-rec? nominal? (fx> new-anc 0) (fx> n-pids 1)
                              (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) n-pids (:- (gpu-prog-max-seq prog) :fixnum)))
                   (let* ((pool   (model-session-gdn-pool rt))
                          (old-mt (full-rt-worker-ctx-mt-slot-id w))
                          (nep    (fx+ (full-rt-worker-ctx-mt-slot-epoch w) 1))
                          (nsid   (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                    (lambda ()
                                      (gdn-pool-alloc-and-snapshot-async!
                                        pool -1 nep (list-ref pids new-anc))))))
                     (when (fx>= (:- nsid :fixnum) 0)
                       (when (fx>= old-mt 0)
                         (%full-rt-span-cleanup-step! "gdn-release-old-mt" (lambda () (gdn-pool-release-slot! pool old-mt))))
                       (set! (full-rt-worker-ctx-mt-slot-id w) (:- nsid :fixnum))
                       (set! (full-rt-worker-ctx-mt-slot-epoch w) nep)
                       (let ((atoks (reverse (%frt-take-rev pids new-anc))))
                         (set! (full-rt-worker-ctx-mt-pf-toks w) atoks)
                         (.call (full-rt-worker-ctx-conv-coord w) .record-live-anchor! atoks 0)))))))
             (res
              (residency-wave-guard-execute!
                (lambda ()
                  (let* ((pdrv-pf (pre-wired-expert-slab-driver-for-prog prog))
                         (inram?  (and pdrv-pf (pre-wired-expert-slab-driver-inram-strided? pdrv-pf)))
                         (bp      (residency-wave-budget-pressure budget))
                         (prs-lv  (cond ((eq? bp 'nominal) 0) ((eq? bp 'critical) 2) (else 1)))
                         (eff-nom (if inram? (fx<= prs-lv 1) nominal?))
                         (hi-cap  (shannon-bpat-inram-prefill-chunk-cap inram? prs-lv (:- (.@ ChatWaveConvergenceSpec. prefill-chunk-cap-prewired) :fixnum) (and (oopp-prefill-enabled?) #t)))
                         (gg-cap  (if inram? (pre-wired-expert-slab-driver-gg-batch-cap pdrv-pf) hi-cap))
                         (eff-cap (if inram?
                                    (if eff-nom (fxmax 64 (fxmin (fxmin hi-cap gg-cap) (fxmax 64 n-pids))) 64)
                                    (live-prefill-effective-chunk-cap (and pdrv-pf #t) eff-nom n-pids hi-cap)))
                         (sk-pool (full-rt-worker-ctx-structural-kv w))
                         (t-env   (or (current-structural-turn-envelope)
                                      (ics-build-structural-turn-envelope turns-str)))
                         (vtrack  (if (ics-resolved-turn-envelope? t-env)
                                    (ics-resolved-turn-envelope-verify-track t-env)
                                    'strict-bit-zero-ulp))
                         (sp-sps  (if (ics-resolved-turn-envelope? t-env)
                                    (ics-resolved-turn-envelope-org-spine-spans t-env)
                                    '()))
                         (org-anc-len (if (and (ics-resolved-turn-envelope? t-env)
                                               (ics-resolved-turn-envelope-has-org-structure? t-env))
                                        (structural-kv-compute-anchor-tok-len rt t-env think? pids n-pids)
                                        0))
                         (org-ttag (if (ics-resolved-turn-envelope? t-env)
                                     (ics-resolved-turn-envelope-tenant-tag t-env) 1))
                         (org-adig (if (ics-resolved-turn-envelope? t-env)
                                     (ics-resolved-turn-envelope-anchor-digest t-env) "")))
                  (with-structural-six-law-oopp
                    (lambda ()
                      (with-prefill-chunk-cap
                        eff-cap
                        (lambda ()
                          (let ((pool (model-session-gdn-pool rt)))
                            (slot-spine-slab-ledger-maybe-spill-branch!
                              (full-rt-worker-ctx-spine-slab-ledger w) prog pool rl-slot rl-slot rl-ack
                              nominal? live-ok? rl-evp? has-rec? eph-tail live-toks (full-rt-worker-ctx-live-kv-len w) live-lcp
                              (full-rt-worker-ctx-mt-slot-id w) (full-rt-worker-ctx-mt-slot-epoch w) (full-rt-worker-ctx-mt-pf-toks w) pids best-live
                              clean-pf-len: (full-rt-worker-ctx-last-clean-pf-len w))
                            ;; Tier B: Unified 5-Mode Structural Org+C4+EMUU-KV Section Assembly (Mode 1A / 2 / 3)
                            (let-values (((sk-ok? sk-tot sk-sv _sk-mode)
                                          (if (and eff-nom (not rl-evp?))
                                            (structural-kv-try-execute-turn!
                                              sk-pool rt prog t-env think? pids n-pids best-live has-rec?)
                                            (values #f 0 0 'cold-prefill))))
                              (if sk-ok?
                                (begin
                                  (%frt-ack-super32-rewind! w 0)
                                  (let ((dpf (fxmax 0 (fx- sk-tot sk-sv 1))))
                                    (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32))))
                                  (cons sk-tot sk-sv))
                                ;; Tier B2 / C: Native `:clan/poo` C4 Org Object-Layer Prefix (`P1..P4` hit on `P5` edit!),
                                ;; Origin-Aligned Stratum-0 `"EMKV2"` Anchor, or Spine Slab Ledger
                                (let-values (((c4-k _c4-lh _c4-lt)
                                              (if (and eff-nom (not rl-evp?)
                                                       (ics-resolved-turn-envelope? t-env)
                                                       (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                                (org-layer-try-mount-longest-prefix!
                                                  sk-pool prog t-env pids n-pids best-live)
                                                (values 0 0 0))))
                                  (let* ((anc-k  (if (or (fx> c4-k 0) (not eff-nom) rl-evp? (fx<= org-anc-len best-live))
                                                   0
                                                   (structural-kv-try-mount-origin-anchor!
                                                     sk-pool prog org-ttag org-adig pids org-anc-len best-live)))
                                         (slab-k (if (or (fx> c4-k 0) (fx> anc-k 0))
                                                   0
                                                   (slot-spine-slab-ledger-try-restore-slab!
                                                     (full-rt-worker-ctx-spine-slab-ledger w) prog rl-slot rl-ack rl-evp?
                                                     pids n-pids best-live has-rec?))))
                                    (cond
                                       ((fx> c4-k 0)
                                        (%frt-ack-super32-rewind! w 0)
                                        (let ((dpf (fxmax 0 (fx- n-pids c4-k 1))))
                                          (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                          (let-values (((tot sv)
                                                        (org-layer-prefill-and-capture-boundaries!
                                                          sk-pool rt prog t-env think? pids n-pids c4-k new-anc
                                                          (and (fx> new-anc c4-k) snap-mt!))))
                                            (when (and (not has-rec?) eff-nom (fx> (:- tot :fixnum) 0))
                                              (org-layer-capture-completed-top! sk-pool prog t-env pids n-pids))
                                            (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                      ((fx> anc-k 0)
                                     (%frt-ack-super32-rewind! w 0)
                                     (let ((dpf (fxmax 0 (fx- n-pids anc-k 1))))
                                       (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                       (let-values (((tot sv) (model-session-continue-encoded-with-anchor!
                                                                rt pids anc-k new-anc (and (fx> new-anc anc-k) snap-mt!))))
                                         (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                    ((fx> slab-k 0)
                                     (structural-kv-pool-record-hit-mode! sk-pool 'emkv2-slab 0.0 0)
                                     (%frt-ack-super32-rewind! w 0)
                                     (let ((dpf (fxmax 0 (fx- n-pids slab-k 1))))
                                       (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                       (let-values (((tot sv) (model-session-continue-encoded-with-anchor!
                                                                rt pids slab-k new-anc (and (fx> new-anc slab-k) snap-mt!))))
                                         (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                    (exact-sl?
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-prefix-slot-id w) 0
                                                     (full-rt-worker-ctx-prefix-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (begin
                                           (%frt-ack-super32-rewind! w clen)
                                           (atomic-box-set! wbox 0)
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids clen clen #f)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    (mt-sl?
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-mt-slot-id w) 0
                                                     (full-rt-worker-ctx-mt-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (let ((dpf (fxmax 0 (fx- n-pids mt-len 1))))
                                           (%frt-ack-super32-rewind! w mt-len)
                                           (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                           (let-values (((tot sv)
                                                         (model-session-continue-encoded-with-anchor!
                                                           rt pids mt-len new-anc (and (fx> new-anc mt-len) snap-mt!))))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    ((or live-ex? gqa-rw?)
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (when gqa-rw?
                                       (gpu-prog-set-pos! prog live-lcp)
                                       (%frt-ack-super32-rewind! w live-lcp))
                                     ;; Zero-extra-GEMM capture of completed C4 POO round layer at `live-lcp`
                                     ;; so interleaved multi-operator switches restore ALL prior rounds in 1 CB!
                                     (when (and (not has-rec?) eff-nom
                                                (ics-resolved-turn-envelope? t-env)
                                                (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                       (org-layer-capture-live-boundary!
                                         sk-pool rt prog t-env think? pids n-pids live-lcp))
                                     (let ((dpf (fxmax 0 (fx- n-pids live-lcp 1))))
                                       (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                       (let-values (((tot sv)
                                                     (model-session-continue-encoded-with-anchor!
                                                       rt pids live-lcp new-anc (and (fx> new-anc live-lcp) snap-mt!))))
                                         (when (and (not has-rec?) eff-nom (fx> (:- tot :fixnum) 0)
                                                    (ics-resolved-turn-envelope? t-env)
                                                    (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                           (org-layer-capture-completed-top! sk-pool prog t-env pids n-pids))
                                         (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                    (slot-ok?
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-prefix-slot-id w) 0
                                                     (full-rt-worker-ctx-prefix-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (let ((dpf (fxmax 0 (fx- n-pids clen 1))))
                                           (%frt-ack-super32-rewind! w clen)
                                           (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                           (let-values (((tot sv)
                                                         (model-session-continue-encoded-with-anchor!
                                                           rt pids clen new-anc (and (fx> new-anc clen) snap-mt!))))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    ((and sys-ok? kv-reuse-ok? (fx> sys-len best-live))
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     ;; `SB-56d` (`RED-NEG-SB-71`): Restore ~6 MiB system-boundary GDN snapshot!
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-sys-slot-id w) 0
                                                     (full-rt-worker-ctx-sys-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (let ((dpf (fxmax 0 (fx- n-pids sys-len 1))))
                                           (%frt-ack-super32-rewind! w sys-len)
                                           (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                           (let-values (((tot sv)
                                                         (model-session-continue-encoded-with-anchor!
                                                           rt pids sys-len new-anc (and (fx> new-anc sys-len) snap-mt!))))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    (else
                                     (structural-kv-pool-record-hit-mode! sk-pool 'cold-prefill 0.0 0)
                                     (full-rt-worker-release-prefix-locked! w #f sys-ok?)
                                     (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                     (cond
                                       ((and has-rec? nominal? (not sys-ok?) (fx>= sys-anc 64) (fx< sys-anc new-anc))
                                        (let ((sys-sub (reverse (%frt-take-rev pids (fx+ sys-anc 1)))))
                                          (let-values (((s-tot _s-sv) (model-session-continue-encoded-with-anchor! rt sys-sub 0 sys-anc snap-sys!)))
                                            (if (fx<= (:- s-tot :fixnum) 0)
                                              (cons (:- s-tot :fixnum) 0)
                                              (let-values (((tot _sv) (model-session-continue-encoded-with-anchor! rt pids sys-anc new-anc snap-mt!)))
                                                (cons (:- tot :fixnum) 0))))))
                                       ;; Capture origin-aligned `"EMKV2"` checkpoints at `:clan/poo` C4 Org layer boundaries (0 extra GEMM!)
                                       ((and (not has-rec?) eff-nom
                                             (ics-resolved-turn-envelope? t-env)
                                             (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                        (let-values (((tot sv)
                                                      (org-layer-prefill-and-capture-boundaries!
                                                        sk-pool rt prog t-env think? pids n-pids 0 new-anc snap-mt!)))
                                          (when (fx> (:- tot :fixnum) 0)
                                            (org-layer-capture-completed-top! sk-pool prog t-env pids n-pids))
                                          (cons (:- tot :fixnum) (:- sv :fixnum))))
                                       ((and (not has-rec?) eff-nom (fx>= org-anc-len 32) (fx< org-anc-len new-anc))
                                        (let* ((anc-toks (reverse (%frt-take-rev pids org-anc-len)))
                                               (snap-anc!
                                                 (lambda ()
                                                   (structural-kv-capture-origin-anchor!
                                                     sk-pool prog org-ttag org-adig anc-toks org-anc-len))))
                                          (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 org-anc-len snap-anc!)))
                                            (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                       (else
                                        (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                          (cons (:- tot :fixnum) (:- sv :fixnum)))))))))))))))
                    verify-track: vtrack n-pids: n-pids org-spine-spans: sp-sps
                    has-structural-org?: (and (ics-resolved-turn-envelope? t-env)
                                              (or (ics-resolved-turn-envelope-has-org-structure? t-env)
                                                  (ics-resolved-turn-envelope-has-org-c4-layers? t-env))))))
                (lambda (_deny) (cons -99 0))
                #f 'primary-gen #f wbox))
             (ntok (:- (car res) :fixnum))
             (sv   (:- (cdr res) :fixnum)))
        (when (fx> ntok 0)
          (let* ((opids (model-session-last-prompt-ids rt))
                 (olen  (if (list? opids) (length opids) 0)))
            (if (fx> olen 1)
              (begin
                (set! (full-rt-worker-ctx-live-kv-rev w) (%frt-take-rev opids (fx- olen 1)))
                (set! (full-rt-worker-ctx-live-kv-len w) (fx- olen 1))
                (set! (full-rt-worker-ctx-last-clean-pf-len w) (fxmax 0 (fx- olen (fxmax 1 eph-tail)))))
              (begin
                (set! (full-rt-worker-ctx-live-kv-rev w) '())
                (set! (full-rt-worker-ctx-live-kv-len w) 0)
                (set! (full-rt-worker-ctx-last-clean-pf-len w) 0)))
            (if (fx> sv 0)
              (begin
                (set! (full-rt-worker-ctx-prefix-hits w) (fx+ (full-rt-worker-ctx-prefix-hits w) 1))
                (set! (full-rt-worker-ctx-prefix-saved w) (fx+ (full-rt-worker-ctx-prefix-saved w) sv)))
              (when (and nominal? (list? opids) (fx> olen 1)
                         (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) olen (:- (gpu-prog-max-seq prog) :fixnum)))
                (let* ((pool   (model-session-gdn-pool rt))
                       (old-ex (full-rt-worker-ctx-prefix-slot-id w))
                       (nep    (fx+ (full-rt-worker-ctx-prefix-slot-epoch w) 1))
                       (sid    (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                 (lambda ()
                                   (gdn-pool-alloc-and-snapshot-async!
                                     pool -1 nep (:- (model-session-next-input-tok rt) :fixnum))))))
                  (when (fx>= (:- sid :fixnum) 0)
                    (when (fx>= old-ex 0)
                      (%full-rt-span-cleanup-step! "gdn-release-old-prefix" (lambda () (gdn-pool-release-slot! pool old-ex))))
                    (set! (full-rt-worker-ctx-prefix-slot-id w) (:- sid :fixnum))
                    (set! (full-rt-worker-ctx-prefix-slot-epoch w) nep)
                    (let ((ptoks (reverse (%frt-take-rev opids (fx- olen 1)))))
                      (set! (full-rt-worker-ctx-prefix-pf-toks w) ptoks)
                      (.call (full-rt-worker-ctx-conv-coord w) .record-live-anchor! ptoks 0))))))))
        (full-rt-worker-drain-evict-locked! w)
        (values ntok sv)))))))

;; ============================================================================
;; 2. Zero-Alloc IDWR TCP SpanEmitter & Guarded Metal WaveActuator
;; ============================================================================

(defstruct idwr-tcp-span-emitter
  (conn
   (seq            : :fixnum)
   (op-code        : :fixnum)
   (tok-status     : :fixnum)
   (enc-frame-fn   : :procedure)
   (write-frame-fn : :procedure)
   (wave-buf       : :u8vector)
   (wave-pos       : :fixnum)
   (step-cnt       : :fixnum)
   (rss-mb         : :fixnum)
   step-cnt-box
   broken-b
   cancel-flag-b)
  final: #t)

(def (%idwr-em-flush! (em : idwr-tcp-span-emitter)) => :void
  (using (e em :- idwr-tcp-span-emitter)
    (when (and (fx> e.wave-pos 0) (fx= (atomic-fxbox-ref e.broken-b (memory-order acquire)) 0))
      (let ((n e.wave-pos))
        (set! e.wave-pos 0)
        (with-catch
          (lambda (_ex)
            (atomic-fxbox-try-transition! e.broken-b 0 1)
            (atomic-fxbox-set! e.cancel-flag-b 1 (memory-order release)))
          (lambda ()
            (host-port-write-subu8vector! e.wave-buf 0 n e.conn)
            (force-output e.conn))))))
  (void))

(def (%idwr-em-delta! (self : idwr-tcp-span-emitter) _req _mod _chat? (text : :string)) => :fixnum
  (using (e self :- idwr-tcp-span-emitter)
    (if (or (fx<= (string-length text) 0)
            (not (fx= (atomic-fxbox-ref e.broken-b (memory-order acquire)) 0)))
      0
      (let* ((u8   (string->utf8 text))
             (plen (u8vector-length u8))
             (need (fx+ 64 plen))
             (hdr  (:- (e.enc-frame-fn e.op-code e.seq e.tok-status
                                       (list 0 e.step-cnt plen e.rss-mb))
                       :u8vector)))
        (set! e.step-cnt (fx+ e.step-cnt 1))
        (atomic-box-update! e.step-cnt-box (lambda (cur) (+ cur 1)))
        (when (fx> (fx+ e.wave-pos need) (u8vector-length e.wave-buf))
          (%idwr-em-flush! self))
        (when (fx= (atomic-fxbox-ref e.broken-b (memory-order acquire)) 0)
          (if (fx> need (u8vector-length e.wave-buf))
            (with-catch
              (lambda (_ex)
                (atomic-fxbox-try-transition! e.broken-b 0 1)
                (atomic-fxbox-set! e.cancel-flag-b 1 (memory-order release)))
              (lambda () (e.write-frame-fn e.conn hdr u8 plen) (force-output e.conn)))
            (let ((off e.wave-pos))
              (subu8vector-move! hdr 0 64 e.wave-buf off)
              (when (fx> plen 0) (subu8vector-move! u8 0 plen e.wave-buf (fx+ off 64)))
              (set! e.wave-pos (fx+ off need))
              (%idwr-em-flush! self))))
        plen))))

(implement SpanEmitterIface idwr-tcp-span-emitter
  (emit-delta!      %idwr-em-delta!)
  (emit-tool-delta! (lambda (_s _r _m _tc _mt _us) 0))
  (emit-final!      (lambda (s _r _m _c _rsn _mt _us) (%idwr-em-flush! s) 0))
  (emit-done!       (lambda (s) (%idwr-em-flush! s) 0)))

(defstruct idwr-metal-wave-actuator
  ((w          : full-rt-worker-ctx)
   (bk         : decode-backend)
   prog
   tenc
   (eos-ids    : :list)
   (pending    : :fixnum)
   (step-seed  : :fixnum)
   (temp       : :flonum)
   (toks-in    : :s32vector)
   (toks-out   : :s32vector)
   (wave-bytes : :integer))
  final: #t)

(def (%idwr-ensure-toks-cap! (a : idwr-metal-wave-actuator) (need : :fixnum)) => :void
  (using (act a :- idwr-metal-wave-actuator)
    (when (fx> need (s32vector-length act.toks-in))
      (let ((cap (fxmax 64 need)))
        (set! act.toks-in (make-s32vector cap 0))
        (set! act.toks-out (make-s32vector cap -1)))))
  (void))

(def (%idwr-act-wave! (self : idwr-metal-wave-actuator)
                      sync-s32 sync-n draft-s32 draft-n _mcde-ok?)
  (using (a self :- idwr-metal-wave-actuator)
    (let* ((w      a.w)
           (sn-lim (if (s32vector? sync-s32) (s32vector-length (:- sync-s32 :s32vector)) 0))
           (dn-lim (if (s32vector? draft-s32) (s32vector-length (:- draft-s32 :s32vector)) 0))
           (sn     (fxmax 0 (fxmin (:- sync-n :fixnum) sn-lim)))
           (dn     (fxmax 0 (fxmin (:- draft-n :fixnum) dn-lim)))
           (_grow  (%idwr-ensure-toks-cap! self (fxmax sn (fx+ 1 dn))))
           (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 dn) #f #f 'primary-gen)))
      (if (not (residency-wave-budget-admit-gpu-wave? budget))
        (vector 0 -1 0 #f 0)
        (let ((sync-ok?
               (if (fx<= sn 0)
                 #t
                 (let ((rc (residency-wave-guard-execute!
                             (lambda ()
                               (s32vector-set! a.toks-in 0 a.pending)
                               (let cp ((i 0 :- :fixnum))
                                 (when (fx< i (fx- sn 1))
                                   (s32vector-set! a.toks-in (fx+ i 1)
                                                   (s32vector-ref (:- sync-s32 :s32vector) i))
                                   (cp (fx+ i 1))))
                               (gpu-prog-sync-forced-span! a.prog a.tenc a.toks-in sn 0))
                             (lambda (_d) -99) #f 'primary-gen)))
                   (if (fx>= (:- rc :fixnum) 0)
                     (begin
                       (let rec ((i 0 :- :fixnum))
                         (when (fx< i sn)
                           (set! (full-rt-worker-ctx-live-kv-rev w)
                                 (cons (s32vector-ref a.toks-in i) (full-rt-worker-ctx-live-kv-rev w)))
                           (rec (fx+ i 1))))
                       (set! (full-rt-worker-ctx-live-kv-len w)
                             (fx+ (full-rt-worker-ctx-live-kv-len w) sn))
                       (set! a.pending (s32vector-ref (:- sync-s32 :s32vector) (fx- sn 1)))
                       #t)
                     #f)))))
          (if (not sync-ok?)
            (vector 0 -1 0 #f 0)
            (let* ((cur-p   (:- ((decode-backend-pos-fn a.bk)) :fixnum))
                   (max-s   (:- ((decode-backend-max-seq-fn a.bk)) :fixnum))
                   (seq-rem (fxmax 0 (fx- max-s 1 cur-p)))
                   (raw-dn  (fxmin dn (fxmin (residency-wave-budget-max-gamma budget) (fxmin 31 seq-rem))))
                   (eff-dn  (cond
                              ((and (fx>= raw-dn 8) (fx<= raw-dn 10)) 7)
                              ((and (fx>= raw-dn 16) (fx<= raw-dn 26)) 15)
                              (else raw-dn)))
                   (sd      a.step-seed))
              (set! a.step-seed (fx+ sd 1))
              (cond
                ((fx<= seq-rem 0) (vector 0 (car a.eos-ids) 0 #f 0))
                ((fx= eff-dn 0)
                 (let ((res (residency-wave-guard-execute!
                              (lambda ()
                                (let-values (((nt nanf) ((decode-backend-step-fn a.bk) a.pending a.temp sd)))
                                  (cons nt nanf)))
                              (lambda (_d) (cons -1 1)) #f 'primary-gen)))
                   (let ((nt (:- (car res) :fixnum)) (nanf (:- (cdr res) :fixnum)))
                     (if (or (fx< nt 0) (not (fx= nanf 0)))
                       (vector 0 -1 0 #f 0)
                       (begin
                         (set! (full-rt-worker-ctx-live-kv-rev w)
                               (cons a.pending (full-rt-worker-ctx-live-kv-rev w)))
                         (set! (full-rt-worker-ctx-live-kv-len w)
                               (fx+ (full-rt-worker-ctx-live-kv-len w) 1))
                         (set! a.pending nt)
                         (vector 0 nt 220 #f a.wave-bytes))))))
                (else
                 (let ((bn (fx+ 1 eff-dn)))
                   (s32vector-set! a.toks-in 0 a.pending)
                   (let cp ((i 0 :- :fixnum))
                     (when (fx< i eff-dn)
                       (s32vector-set! a.toks-in (fx+ i 1) (s32vector-ref (:- draft-s32 :s32vector) i))
                       (cp (fx+ i 1))))
                   (let ((res (residency-wave-guard-execute!
                                (lambda ()
                                  (let-values (((na nanf)
                                                ((decode-backend-verify-batch-fn a.bk)
                                                 a.toks-in bn a.temp sd a.toks-out)))
                                    (cons na nanf)))
                                (lambda (_d) (cons 0 1)) #f 'primary-gen)))
                     (let ((na (:- (car res) :fixnum)) (nanf (:- (cdr res) :fixnum)))
                       (if (or (fx<= na 0) (not (fx= nanf 0)))
                         (vector 0 -1 0 #f 0)
                         (let* ((acc (fxmax 0 (fxmin eff-dn (fx- na 1))))
                                (bt  (s32vector-ref a.toks-out acc)))
                           (let rec ((i 0 :- :fixnum))
                             (when (fx< i na)
                               (set! (full-rt-worker-ctx-live-kv-rev w)
                                     (cons (s32vector-ref a.toks-in i) (full-rt-worker-ctx-live-kv-rev w)))
                               (rec (fx+ i 1))))
                           (set! (full-rt-worker-ctx-live-kv-len w)
                                 (fx+ (full-rt-worker-ctx-live-kv-len w) na))
                           (set! a.pending bt)
                           (vector acc bt (if (fx> acc 0) 60 220) #f a.wave-bytes)))))))))))))))

(implement WaveActuatorIface idwr-metal-wave-actuator
  (exec-coalesced-wave! %idwr-act-wave!))

(def (full-rt-worker-run-span-first-stream! (st : full-rt-worker-ctx)
                                            (bk : decode-backend)
                                            conn (seq : :fixnum)
                                            (op-code : :fixnum) (tok-status : :fixnum)
                                            (enc-frame-fn : :procedure) (write-frame-fn : :procedure)
                                            (wave-buf : :u8vector) (out-u8 : :u8vector)
                                            (rss0 : :fixnum) step-cnt-box
                                            (max-toks : :fixnum) (temp : :flonum) (seed : :fixnum))
  (let* ((rt    (full-rt-worker-ctx-rt st))
         (t-sp0 (host-clock-now-s))
         (sup   (or (full-rt-worker-ctx-span-sup st)
                    (let ((s (start-span-kernel-supervisor!)))
                      (set! (full-rt-worker-ctx-span-sup st) s)
                      s)))
         (pids  (model-session-last-prompt-ids rt))
         (sd    (suffix-drafter-ingest-list! (make-suffix-drafter 2 8 8192)
                  (if (list? pids) pids '())))
         (plan  (compile-turn-span-plan
                  DefaultSpanServingEngine. CodingEditRegime.
                  `((suffix-drafter . ,sd) (temperature . ,temp))))
         (brk-b (make-atomic-fxbox 0))
         (cnc-b (make-atomic-fxbox 0))
         (em-raw (make-idwr-tcp-span-emitter
                   conn seq op-code tok-status enc-frame-fn write-frame-fn
                   wave-buf 0 0 rss0 step-cnt-box brk-b cnc-b))
         (prog  (model-session-graph rt))
         (eoss  (let ((es (model-session-eos-ids rt))) (if (pair? es) es '(-1))))
         (act-raw (make-idwr-metal-wave-actuator
                    st bk prog (make-metal-tape-encoder prog) eoss
                    (:- (model-session-next-input-tok rt) :fixnum)
                    seed temp (make-s32vector 64 0) (make-s32vector 64 -1)
                    2300000000))
         (dec-fn (lambda (tid)
                   (if (or (not (fixnum? tid)) (fx< tid 0))
                     ""
                     (let ((pl (:- (model-session-decode-token->utf8! rt tid #f out-u8) :fixnum)))
                       (if (fx> pl 0) (utf8->string (subu8vector out-u8 0 pl)) "")))))
         (rcpt  (execute-span-turn-actor!
                  sup
                  (make-span-turn-request
                    (string-append "idwr-" (number->string seq))
                    "idwr-metal" #t max-toks 1
                    (:- (model-session-next-input-tok rt) :fixnum)
                    plan (SpanEmitterIface em-raw) (WaveActuatorIface act-raw)
                    dec-fn #f #f cnc-b eoss '()
                    2300000000 0 36 0 10.0 2.0 0.5)))
         (sp-ms (inexact->exact (round (* (- (host-clock-now-s) t-sp0) 1000.0))))
         (gtoks (span-turn-receipt-total-tokens rcpt))
         (gwvs  (span-turn-receipt-gpu-waves rcpt))
         (r2acc (span-turn-receipt-r2-draft-accepted rcpt))
         (tau100 (inexact->exact (round (* (/ (exact->inexact (fxmax 1 gtoks))
                                              (exact->inexact (fxmax 1 gwvs))) 100.0)))))
    (values (vector gtoks gwvs r2acc r2acc tau100 sp-ms)
            (not (fx= (atomic-fxbox-ref brk-b (memory-order acquire)) 0)))))

;; Fail-closed cross-model Trace-JIT & Law 26 Stratum-Spine Slab invalidation on slot hot-swap.
(def (full-rt-worker-invalidate-trace-jit-locked! (st : full-rt-worker-ctx)) => :void
  (slot-spine-slab-ledger-clear! (full-rt-worker-ctx-spine-slab-ledger st))
  (set! (full-rt-worker-ctx-trace-jit st) #f)
  (set! (full-rt-worker-ctx-trace-jit-slot st) 0)
  (set! (full-rt-worker-ctx-trace-jit-vocab st) 0)
  (void))

;; Law 25/26 multi-branch Host-RAM stratum-spine & Super32 anchor sync (`SAC-22`/`SAC-25`).
(def (full-rt-worker-sync-spine-anchors-locked!
       (st : full-rt-worker-ctx) (req-slot : :fixnum) (saved-toks : :fixnum) (total-toks : :fixnum)
       (turns-str : :string := "") (think? : :boolean := #f)) => :fixnum
  (let* ((rt   (full-rt-worker-ctx-rt st)) (pids (if rt (model-session-last-prompt-ids rt) '()))
         (ack  (full-rt-worker-ctx-prefix-evict-ack st))
         (evp? (not (fx= (:- (atomic-fxbox-ref (full-rt-worker-ctx-prefix-evict-req-b st) (memory-order acquire)) :fixnum) ack))))
    (slot-spine-slab-ledger-sync-anchors!
      (full-rt-worker-ctx-spine-slab-ledger st) (full-rt-worker-ctx-c4-stack st)
      req-slot (full-rt-worker-ctx-active-slot st) ack ack (if (list? pids) pids '())
      (list (length (full-rt-worker-ctx-prefix-pf-toks st)) (length (full-rt-worker-ctx-mt-pf-toks st)))
      saved-toks total-toks evp? 16 rt-opt: rt turns-str: turns-str think?: think?)))

;; Return active slot's persistent TraceJitWaveBridge, rebuilding fail-closed on scope mismatch.
(def (full-rt-worker-ensure-trace-jit-locked! (st : full-rt-worker-ctx))
  (let* ((rt (full-rt-worker-ctx-rt st)) (slot (full-rt-worker-ctx-active-slot st))
         (voc (if rt (:- (model-session-vocab-size rt) :fixnum) 0)) (cur (full-rt-worker-ctx-trace-jit st)))
    (if (not rt) (begin (full-rt-worker-invalidate-trace-jit-locked! st) #f)
      (if (and (trace-jit-wave-bridge? cur)
               (trace-jit-slot-scope-valid? (full-rt-worker-ctx-trace-jit-slot st) slot
                                            (full-rt-worker-ctx-trace-jit-vocab st) voc))
        cur
        (let ((br (create-trace-jit-wave-bridge prog-opt: (model-session-graph rt) promote-hits: 1)))
          (trace-jit-bridge-set-eos-ids! br (model-session-eos-ids rt))
          (set! (full-rt-worker-ctx-trace-jit st) br)
          (set! (full-rt-worker-ctx-trace-jit-slot st) slot)
          (set! (full-rt-worker-ctx-trace-jit-vocab st) voc) br)))))

;; Cancel active background PTE-wiring worker and join it before session close/swap.
(def (full-rt-worker-cancel-and-drain-prefetch-locked! (st : full-rt-worker-ctx)) => :boolean
  (weight-wiring-cancel-and-drain! (full-rt-worker-ctx-wiring st)))

;; Off-lock generation-guarded resumable MAP_SHARED MADV_WILLNEED PTE pre-wiring.
(def (full-rt-worker-spawn-weight-wiring-locked!
       (st : full-rt-worker-ctx) (gguf : :string) active-turns-fn avail-ram-fn (floor-mb : :fixnum := 8192)
       (swap-pressure-fn (lambda () (values 0 0)))) => :boolean
  (let ((prog (and (full-rt-worker-ctx-rt st) (model-session-graph (full-rt-worker-ctx-rt st)))))
    (weight-wiring-start! (full-rt-worker-ctx-wiring st) prog gguf active-turns-fn avail-ram-fn floor-mb swap-pressure-fn)))

;; Resume paused PTE wiring quiescently from the saved cursor when `active-turns == 0`.
(def (full-rt-worker-resume-weight-wiring-locked!
       (st : full-rt-worker-ctx) active-turns-fn avail-ram-fn (floor-mb : :fixnum := 8192)
       (swap-pressure-fn (lambda () (values 0 0)))) => :boolean
  (let ((prog (and (full-rt-worker-ctx-rt st) (model-session-graph (full-rt-worker-ctx-rt st)))))
    (weight-wiring-resume! (full-rt-worker-ctx-wiring st) prog active-turns-fn avail-ram-fn floor-mb swap-pressure-fn)))

(def (full-rt-worker-wiring-stats (st : full-rt-worker-ctx))
  (weight-wiring-stats (full-rt-worker-ctx-wiring st)))

;; Quiescent deferred weight-arena + megakernel + certified Super32 + MoE holographic upgrade.
(def (full-rt-worker-upgrade-arena-locked!
       (st : full-rt-worker-ctx) (active-turns : :fixnum) (avail-ram-mb : :fixnum) (floor-ram-mb : :fixnum := 8192)
       (swap-used-mb : :fixnum := 0) (pressure-level : :fixnum := 0) (skip-cs32? : :boolean := #f)
       (skip-prewarm? : :boolean := #f)) => :boolean
  (let ((rt (full-rt-worker-ctx-rt st)) (c4 (full-rt-worker-ctx-c4-stack st)))
    (if (and rt (c4-rewriter-stack? c4))
      (let* ((prog (model-session-graph rt))
             (tenc (make-metal-tape-encoder prog))
             (pool (slot-natural-fork-ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)))
             (up?  (rewriter-stack-upgrade-deferred-arena!
                     c4 prog tenc active-turns avail-ram-mb floor-ram-mb
                     allow-sync-pack?: #t swap-used-mb: swap-used-mb pressure-level: pressure-level
                     skip-certified-super32?: skip-cs32?)))
        (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
        (let ((prn? (slot-natural-fork-enable-pruner-quiescent! (full-rt-worker-ctx-actuator st) active-turns avail-ram-mb floor-ram-mb)))
          (unless skip-prewarm?
            (slot-prewarm-after-upgrade! prog tenc c4 up? gdn-pool-opt: pool pruner-enabled?: prn?))) up?)
      #f)))
