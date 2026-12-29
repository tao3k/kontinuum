;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Worker context state, LCP prefix lifecycle, and breaker synchronization.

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
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/decode-optimality-policy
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
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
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

(export #t)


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
