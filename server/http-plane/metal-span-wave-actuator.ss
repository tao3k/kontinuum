;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/metal-span-wave-actuator
;;; Feature:   Real-Weight Live Metal Span-First (`WaveActuatorIface`) and
;;;            Space-Like M-Cone (`BatchedWaveActuatorIface`) Continuation
;;;            Actuator bridging live Apple Silicon Metal / CPU engines
;;;            (`smp-exec-spec-wave-core!`) with:
;;;              1. Single-machine `ResidencyWaveGuard` RAII `'primary-gen`
;;;                 wave borrows, `'warn` gamma/hole clamping + VSync pacing,
;;;                 and fail-closed `'critical`/hibernated denial (`0` waves);
;;;              2. Cooperative `vm-run-quantum!` mutual exclusion against
;;;                 `scheduler-loop!` in live `kontinuum serve` mode, plus
;;;                 zero-overhead direct mode for standalone real-weight E2E;
;;;              3. 0-ULP exact greedy coalesced verification parity for BOTH
;;;                 Paged-KV (`openjev-4b`, Gemma) AND Hybrid Decoupled-SSM
;;;                 (`Qwen4-35B-A3B`) models;
;;;              4. Exact-once zero-leak `with-cleanup-fast` KV & hole COW
;;;                 fork reclamation (`live_cow_slabs_delta == 0` ALWAYS);
;;;              5. 128B `still`-slab Prometheus collector
;;;                 `MetalSpanActuatorCollector.`.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/interface
        :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        :tao3k/kontinuum/server/continuation-plane/continuation-vm-spec
        :tao3k/kontinuum/server/compute-plane/spec-verify
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor)

(export
  ;; 1. 128B `still`-Slab Real-Weight Metal Span Telemetry
  default-metal-span-actuator-telemetry-sink
  MetalSpanActuatorCollector.
  reset-metal-span-actuator-telemetry!
  metal-span-actuator-telemetry-snapshot
  metal-span-actuator-telemetry-hash

  ;; 2. Real-Weight Metal Span & M-Cone Session (`WaveActuatorIface` + `BatchedWaveActuatorIface`)
  (struct-out metal-span-session)
  metal-span-session-wave-actuator
  metal-span-session-batched-actuator
  metal-span-session-prompt-tokens
  metal-span-session-first-tok
  metal-span-session-decode-piece-fn
  metal-span-session-eos-id
  open-direct-metal-span-session!
  open-server-metal-span-session!
  close-metal-span-session!
  with-direct-metal-span-session
  with-server-metal-span-session
  make-server-metal-span-session-opener

  ;; 3. Reference 1-Token Sequential Greedy Baseline (For Live 0-ULP Parity Checks)
  run-metal-sequential-greedy-baseline!)

;; ============================================================================
;; 1. 128B `still`-Slab Real-Weight Metal Span Telemetry
;; ============================================================================

;; Slots:
;;   0=sessions-opened       1=waves-executed       2=tokens-verified
;;   3=drafts-proposed       4=drafts-accepted      5=sync-tokens-flushed
;;   6=mcone-holes-batched   7=residency-denials    8=cow-slabs-released
;;   9=prefill-tokens       10=wave-errors         11=prefix-anchor-hits
;;  12=prefix-tokens-saved  13=prefix-evictions
(def default-metal-span-actuator-telemetry-sink
  (make-still-telemetry-sink
    16
    '(metal-span-sessions-opened
      metal-span-waves-executed
      metal-span-tokens-verified
      metal-span-drafts-proposed
      metal-span-drafts-accepted
      metal-span-sync-tokens-flushed
      metal-span-mcone-holes-batched
      metal-span-residency-denials
      metal-span-cow-slabs-released
      metal-span-prefill-tokens
      metal-span-wave-errors
      metal-span-prefix-anchor-hits
      metal-span-prefix-tokens-saved
      metal-span-prefix-evictions)))

(.def (MetalSpanActuatorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'real-weight-metal-span-actuator-telemetry
  implementation-name: 'still-slab-backed-metal-span-actuator-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-metal-span-actuator-telemetry-sink)

(def (reset-metal-span-actuator-telemetry!) => :void
  (telemetry-sink-reset! default-metal-span-actuator-telemetry-sink)
  (void))

(def (%ms-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-metal-span-actuator-telemetry-sink idx)))
    s))

(def (metal-span-actuator-telemetry-snapshot) => :list
  (let* ((waves (%ms-slot 1))
         (toks  (%ms-slot 2))
         (prop  (%ms-slot 3))
         (acc   (%ms-slot 4))
         (tpw-x100 (if (fx> waves 0) (fxquotient (fx* toks 100) waves) 0))
         (acc-pct  (if (fx> prop 0)  (fxquotient (fx* acc 100) prop) 0)))
    `((sessions-opened         . ,(%ms-slot 0))
      (waves-executed          . ,waves)
      (tokens-verified         . ,toks)
      (tokens-per-wave-x100    . ,tpw-x100)
      (drafts-proposed         . ,prop)
      (drafts-accepted         . ,acc)
      (draft-accept-pct        . ,acc-pct)
      (sync-tokens-flushed     . ,(%ms-slot 5))
      (mcone-holes-batched     . ,(%ms-slot 6))
      (residency-denials       . ,(%ms-slot 7))
      (cow-slabs-released      . ,(%ms-slot 8))
      (prefill-tokens          . ,(%ms-slot 9))
      (wave-errors             . ,(%ms-slot 10))
      (prefix-anchor-hits      . ,(%ms-slot 11))
      (prefix-tokens-saved     . ,(%ms-slot 12))
      (prefix-evictions        . ,(%ms-slot 13)))))

(def (metal-span-actuator-telemetry-hash)
  (let ((s (metal-span-actuator-telemetry-snapshot)))
    (hash ("sessions_opened"       (cdr (assq 'sessions-opened s)))
          ("waves_executed"        (cdr (assq 'waves-executed s)))
          ("tokens_verified"       (cdr (assq 'tokens-verified s)))
          ("tokens_per_wave_x100"  (cdr (assq 'tokens-per-wave-x100 s)))
          ("drafts_proposed"       (cdr (assq 'drafts-proposed s)))
          ("drafts_accepted"       (cdr (assq 'drafts-accepted s)))
          ("draft_accept_pct"      (cdr (assq 'draft-accept-pct s)))
          ("sync_tokens_flushed"   (cdr (assq 'sync-tokens-flushed s)))
          ("mcone_holes_batched"   (cdr (assq 'mcone-holes-batched s)))
          ("residency_denials"     (cdr (assq 'residency-denials s)))
          ("cow_slabs_released"    (cdr (assq 'cow-slabs-released s)))
          ("prefill_tokens"        (cdr (assq 'prefill-tokens s)))
          ("wave_errors"           (cdr (assq 'wave-errors s)))
          ("prefix_anchor_hits"    (cdr (assq 'prefix-anchor-hits s)))
          ("prefix_tokens_saved"   (cdr (assq 'prefix-tokens-saved s)))
          ("prefix_evictions"      (cdr (assq 'prefix-evictions s))))))

;; ============================================================================
;; 2. Real-Weight Metal Span & M-Cone Session Record
;; ============================================================================

;; Per-hole COW cursor for Tier 2 space-like M-Cone batched Metal execution.
(defstruct metal-hole-cursor
  ((seq         : :t)
   (cur-pos     : :fixnum)
   (pending-tok : :fixnum)
   (dec-step    : :fixnum))
  final: #t)

(defstruct metal-span-session
  ((server-opt     : :t)       ;; #f (direct) or server-state (cooperative vm-run-quantum!)
   (model          : :t)
   (engine         : :t)
   (arena          : :t)
   (bctx           : :t)
   (tok            : :t)
   (max-batch      : :fixnum)
   (max-seq-len    : :fixnum)
   (prefill-chunk  : :fixnum)
   (det-gemm       : :fixnum)
   (eos-id         : :fixnum)
   (wave-bytes     : :integer)
   (fg-opt         : :t)       ;; #f (process default) or memory-floor-gov
   (track-id       : :symbol)
   (direct?        : :boolean)
   (vm-registered? : :boolean)
   (prompt-tokens  : :list)
   (first-tok      : :fixnum)
   (base-seq       : :t)       ;; primary committed KV sequence
   (cur-pos        : :fixnum)
   (pending-tok    : :fixnum)
   (dec-step       : :fixnum)
   (cdfa-opt       : :t)
   (dfa-state      : :fixnum)
   (hole-cursors   : :t)       ;; hash-table: hole-id -> metal-hole-cursor
   (sess-mu        : :mutex)
   (closed-b       : :t)       ;; atomic-fxbox exact-once release latch
   (out-toks       : :s32vector)
   (out-cnts       : :u32vector)
   (out-eff-w      : :u32vector)
   (out-hashes     : :u64vector)
   (out-clps       : :f64vector)
   (out-tcnts      : :s32vector)
   (out-tids       : :s32vector)
   (out-tlps       : :f64vector)
   (out-stride     : :fixnum))
  final: #t)

(def (%session-await-fn (sess : metal-span-session))
  (using (ms sess :- metal-span-session)
    (if (server-state? ms.server-opt)
      (lambda (tkt bc)
        (await-engine-ticket-coop! (:- ms.server-opt server-state) tkt bc))
      (lambda (tkt bc)
        (c-kont-engine-batch-await ms.engine tkt bc)))))

(def (%session-run-quantum! (sess : metal-span-session) (thunk : :procedure))
  (using (ms sess :- metal-span-session)
    (if (and (not ms.direct?) (server-state? ms.server-opt))
      (vm-run-quantum! (:- ms.server-opt server-state) #f thunk)
      (thunk))))

(def (%session-exec-bctx! (sess : metal-span-session) (logits-mode : :fixnum)) => :fixnum
  (using (ms sess :- metal-span-session)
    (if (fx> (c-kont-engine-supports-async-pipeline ms.engine) 0)
      (let ((tkt (c-kont-engine-batch-submit-async ms.engine ms.bctx ms.det-gemm logits-mode)))
        (if tkt
          (:- ((%session-await-fn sess) tkt ms.bctx) :fixnum)
          -1))
      (:- (c-kont-engine-batch-exec ms.engine ms.bctx ms.det-gemm logits-mode) :fixnum))))

(def (%session-prefill-tokens! (sess : metal-span-session)
                               (seq : :t)
                               (pvec : :vector)
                               (start-pos : :fixnum)
                               (end-pos : :fixnum)) => :boolean
  (using (ms sess :- metal-span-session)
    (let ((chunk (fxmax 1 (fxmin 64 (fxmin ms.prefill-chunk ms.max-batch)))))
      (let lp ((pos start-pos :- :fixnum)) => :boolean
        (cond
         ((fx>= pos end-pos) #t)
         ((and (not ms.direct?) (server-shutting-down?)) #f)
         (else
          (let* ((hi  (fxmin end-pos (fx+ pos chunk)))
                 (cnt (fx- hi pos))
                 (rc  (residency-wave-guard-execute!
                        (lambda ()
                          (%session-run-quantum!
                            sess
                            (lambda ()
                              (c-kont-batch-reset ms.bctx)
                              (let push ((i pos :- :fixnum))
                                (when (fx< i hi)
                                  (c-kont-batch-push-unmasked ms.bctx seq i (vector-ref pvec i))
                                  (push (fx+ i 1))))
                              (%session-exec-bctx! sess 0))))
                        (lambda (_deny)
                          (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                          -99)
                        ms.fg-opt ms.track-id)))
            (if (fx= (:- rc :fixnum) cnt)
              (begin
                (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 9 cnt)
                (lp hi))
              #f))))))))

(def (%session-advance-dfa! (ms : metal-span-session) (tid : :fixnum)) => :void
  (when (and ms.cdfa-opt (fx>= ms.dfa-state 0) (fx>= tid 0))
    (let ((ns (:- (emmu-dfa-step-token ms.cdfa-opt ms.tok ms.dfa-state tid) :fixnum)))
      (when (fx>= ns 0)
        (set! ms.dfa-state ns))))
  (void))

;; Flush R1 DFA-forced tokens (`sync-s32[0..sync-n-1]`) into `seq` with
;; `logits-mode = 0` (no lm_head matmul!), chunked strictly by `ms.max-batch`
;; (`RT-121c`), advancing `cur-pos` by `sync-n` and updating `pending-tok`.
(def (%session-flush-sync-span! (sess : metal-span-session)
                                (sync-s32 : :s32vector)
                                (sync-n : :fixnum)) => :boolean
  (using (ms sess :- metal-span-session)
    (let ((eff-n (fxmin (fxmax 0 sync-n) (s32vector-length sync-s32))))
      (if (fx<= eff-n 0)
        #t
        (let ((need-end (fx+ ms.cur-pos eff-n))
              (chunk    (fxmax 1 ms.max-batch)))
          (if (fx>= need-end ms.max-seq-len)
            #f
            (let lp-c ((off 0 :- :fixnum)) => :boolean
              (if (fx>= off eff-n)
                #t
                (let* ((cnt (fxmin chunk (fx- eff-n off)))
                       (rc  (residency-wave-guard-execute!
                              (lambda ()
                                (%session-run-quantum!
                                  sess
                                  (lambda ()
                                    (c-kont-batch-reset ms.bctx)
                                    (c-kont-batch-push-unmasked ms.bctx ms.base-seq ms.cur-pos ms.pending-tok)
                                    (let lp ((i 0 :- :fixnum))
                                      (when (fx< i (fx- cnt 1))
                                        (c-kont-batch-push-unmasked
                                          ms.bctx ms.base-seq
                                          (fx+ ms.cur-pos 1 i)
                                          (s32vector-ref sync-s32 (fx+ off i)))
                                        (lp (fx+ i 1))))
                                    (%session-exec-bctx! sess 0))))
                              (lambda (_deny)
                                (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                -99)
                              ms.fg-opt ms.track-id)))
                  (if (fx= (:- rc :fixnum) cnt)
                    (begin
                      (let dlp ((i 0 :- :fixnum))
                        (when (fx< i cnt)
                          (%session-advance-dfa! ms (s32vector-ref sync-s32 (fx+ off i)))
                          (dlp (fx+ i 1))))
                      (set! ms.cur-pos (fx+ ms.cur-pos cnt))
                      (set! ms.pending-tok (s32vector-ref sync-s32 (fx+ off cnt -1)))
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 5 cnt)
                      (lp-c (fx+ off cnt)))
                    #f))))))))))

;; ============================================================================
;; 3. Plane-3 `WaveActuatorIface` & `BatchedWaveActuatorIface` Implementations
;; ============================================================================

(def (%metal-exec-coalesced-wave! (self : metal-span-session)
                                  sync-s32 sync-n draft-s32 draft-n _mcde-ok?)
  (using (ms self :- metal-span-session)
    (if (not (fx= (atomic-fxbox-ref ms.closed-b (memory-order acquire)) 0))
      (vector 0 -1 0 #f 0)
      (with-owned-mutex-wait ms.sess-mu
        ;; RT-121a: Re-verify closed & base-seq INSIDE `ms.sess-mu` (zero UAF TOCTOU!)
        (if (or (not (fx= (atomic-fxbox-ref ms.closed-b (memory-order acquire)) 0))
                (not ms.base-seq))
          (vector 0 -1 0 #f 0)
          (let* ((sn     (fxmax 0 (:- sync-n :fixnum)))
                 (dn     (fxmax 0 (:- draft-n :fixnum)))
                 ;; RT-121b: Pass `#f` for holes/vsync so concave hardware breaker caps govern!
                 (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 dn) #f ms.fg-opt ms.track-id)))
          (if (not (residency-wave-budget-admit-gpu-wave? budget))
            (begin
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
              (vector 0 -1 0 #f 0))
            (if (and (fx> sn 0) (not (%session-flush-sync-span! ms (:- sync-s32 :s32vector) sn)))
              (begin
                (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                (vector 0 -1 0 #f 0))
              (let* ((seq-rem  (fxmax 0 (fx- ms.max-seq-len 1 ms.cur-pos)))
                     (bat-cap  (fxmax 0 (fx- (fxmin ms.max-batch (fx- ms.out-stride 1)) 1)))
                     (eff-dn   (fxmin dn (fxmin (residency-wave-budget-max-gamma budget)
                                                (fxmin seq-rem bat-cap)))))
                (if (fx>= ms.cur-pos ms.max-seq-len)
                  (vector 0 ms.eos-id 0 #f 0)
                  (let* ((dvec  (if (and (fx> eff-dn 0) (s32vector? draft-s32))
                                  (:- draft-s32 :s32vector)
                                  '#s32()))
                         (desc  (vector ms.base-seq ms.cur-pos ms.pending-tok
                                        dvec 0 eff-dn
                                        #f ms.cdfa-opt ms.dfa-state
                                        '() #f #f ms.dec-step))
                         (descs (vector desc))
                         (rc    (residency-wave-guard-execute!
                                  (lambda ()
                                    (%session-run-quantum!
                                      ms
                                      (lambda ()
                                        (smp-exec-spec-wave-core!
                                          ms.engine ms.model ms.bctx ms.tok
                                          ms.max-batch ms.max-seq-len
                                          (%session-await-fn ms)
                                          descs ms.eos-id ms.det-gemm #f
                                          ms.out-stride ms.out-toks ms.out-cnts ms.out-eff-w
                                          ms.out-hashes ms.out-clps ms.out-tcnts
                                          ms.out-tids ms.out-tlps 1))))
                                  (lambda (_deny)
                                    (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                    -99)
                                  ms.fg-opt ms.track-id)))
                    (if (not (fx= (:- rc :fixnum) 1))
                      (begin
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                        (vector 0 -1 0 #f 0))
                      (let* ((cnt       (fxmax 1 (:- (u32vector-ref ms.out-cnts 0) :fixnum)))
                             (acc-draft (fxmax 0 (fx- cnt 1)))
                             (bonus-tok (s32vector-ref ms.out-toks acc-draft)))
                        (when ms.cdfa-opt
                          (let dlp ((i 0 :- :fixnum))
                            (when (fx< i cnt)
                              (%session-advance-dfa! ms (s32vector-ref ms.out-toks i))
                              (dlp (fx+ i 1)))))
                        (set! ms.cur-pos (fx+ ms.cur-pos cnt))
                        (set! ms.pending-tok bonus-tok)
                        (set! ms.dec-step (fx+ ms.dec-step cnt))
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 cnt)
                        (when (fx> eff-dn 0)
                          (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 3 eff-dn))
                        (when (fx> acc-draft 0)
                          (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 4 acc-draft))
                        (vector acc-draft bonus-tok (if (fx> acc-draft 0) 60 220) #f ms.wave-bytes))))))))))))))

(def (%session-ensure-hole-cursor! (ms : metal-span-session) (hid : :fixnum))
  (let ((existing (hash-get ms.hole-cursors hid)))
    (if (metal-hole-cursor? existing)
      existing
      (let ((forked (emmu-seq-fork ms.base-seq)))
        (if (not forked)
          #f
          (let ((hc (make-metal-hole-cursor forked ms.cur-pos ms.pending-tok 0)))
            (hash-put! ms.hole-cursors hid hc)
            hc))))))

;; Coalesced space-like M-Cone batched Metal wave across `bn` parked holes:
;; forks O(1) COW sequences from `base-seq` and executes ALL active holes
;; in ONE SINGLE `smp-exec-spec-wave-core!` Metal wave!
(def (%metal-exec-batched-mcone-wave! (self : metal-span-session)
                                      hole-ids _sync-vecs _sync-lens
                                      draft-vecs draft-lens _cone-masks batch-n _mcde-flags)
  (using (ms self :- metal-span-session)
    (let ((bn (fxmax 0 (:- batch-n :fixnum))))
      (if (or (fx<= bn 0)
              (not (fx= (atomic-fxbox-ref ms.closed-b (memory-order acquire)) 0)))
        (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
        (with-owned-mutex-wait ms.sess-mu
          ;; RT-121a/c: Re-verify closed/base-seq inside lock & bound `cap-h` by input vector lengths!
          (if (or (not (fx= (atomic-fxbox-ref ms.closed-b (memory-order acquire)) 0))
                  (not ms.base-seq)
                  (not (s32vector? hole-ids))
                  (not (s32vector? draft-lens))
                  (not (vector? draft-vecs)))
            (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
            (let* ((budget (residency-wave-guard-snapshot-budget bn #f #f ms.fg-opt ms.track-id))
                   (cap-h  (fxmin bn
                                  (fxmin (residency-wave-budget-max-holes budget)
                                         (fxmin (u32vector-length ms.out-cnts)
                                                (fxmin (s32vector-length (:- hole-ids :s32vector))
                                                       (fxmin (s32vector-length (:- draft-lens :s32vector))
                                                              (vector-length (:- draft-vecs :vector))))))))
                 (cap-g  (fxmin (residency-wave-budget-max-gamma budget)
                                (fxmax 0 (fx- ms.out-stride 1)))))
            (if (or (not (residency-wave-budget-admit-gpu-wave? budget))
                    (fx<= cap-h 0))
              (begin
                (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))
              (let* ((out-vec  (make-vector bn (vector 0 -1 0 #f 1000 200 100)))
                     (descs    (make-vector cap-h #f))
                     (cursors  (make-vector cap-h #f))
                     (stage-ok? #t))
                (let prep ((i 0 :- :fixnum))
                  (when (and stage-ok? (fx< i cap-h))
                    (let* ((hid (s32vector-ref (:- hole-ids :s32vector) i))
                           (hc  (%session-ensure-hole-cursor! ms hid)))
                      (if (not (metal-hole-cursor? hc))
                        (set! stage-ok? #f)
                        (using (c hc :- metal-hole-cursor)
                          (let* ((raw-dl (s32vector-ref (:- draft-lens :s32vector) i))
                                 (dv-raw (vector-ref (:- draft-vecs :vector) i))
                                 (seq-rm (fxmax 0 (fx- ms.max-seq-len 1 c.cur-pos)))
                                 (eff-dl (if (and (s32vector? dv-raw) (fx> raw-dl 0))
                                           (fxmin raw-dl (fxmin cap-g seq-rm))
                                           0)))
                            (vector-set! cursors i c)
                            (vector-set! descs i
                              (vector c.seq c.cur-pos c.pending-tok
                                      (if (fx> eff-dl 0) dv-raw '#s32())
                                      0 eff-dl #f #f -1 '() #f #f c.dec-step))))))
                    (prep (fx+ i 1))))
                (if (not stage-ok?)
                  (vector out-vec 0)
                  (let ((rc (residency-wave-guard-execute!
                              (lambda ()
                                (%session-run-quantum!
                                  ms
                                  (lambda ()
                                    (smp-exec-spec-wave-core!
                                      ms.engine ms.model ms.bctx ms.tok
                                      ms.max-batch ms.max-seq-len
                                      (%session-await-fn ms)
                                      descs ms.eos-id ms.det-gemm #f
                                      ms.out-stride ms.out-toks ms.out-cnts ms.out-eff-w
                                      ms.out-hashes ms.out-clps ms.out-tcnts
                                      ms.out-tids ms.out-tlps 1))))
                              (lambda (_deny)
                                (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                -99)
                              ms.fg-opt ms.track-id)))
                    (if (not (fx= (:- rc :fixnum) cap-h))
                      (begin
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                        (vector out-vec 0))
                      (let ((tot-toks 0) (tot-acc 0))
                        (let unpack ((i 0 :- :fixnum))
                          (when (fx< i cap-h)
                            (let* ((c    (:- (vector-ref cursors i) metal-hole-cursor))
                                   (base (fx* i ms.out-stride))
                                   (cnt  (fxmax 1 (:- (u32vector-ref ms.out-cnts i) :fixnum)))
                                   (acc  (fxmax 0 (fx- cnt 1)))
                                   (btok (s32vector-ref ms.out-toks (fx+ base acc))))
                              (set! (metal-hole-cursor-cur-pos c) (fx+ (metal-hole-cursor-cur-pos c) cnt))
                              (set! (metal-hole-cursor-pending-tok c) btok)
                              (set! (metal-hole-cursor-dec-step c) (fx+ (metal-hole-cursor-dec-step c) cnt))
                              (set! tot-toks (fx+ tot-toks cnt))
                              (set! tot-acc  (fx+ tot-acc acc))
                              (vector-set! out-vec i (vector acc btok 120 #f 1000 200 100)))
                            (unpack (fx+ i 1))))
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 tot-toks)
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 6 cap-h)
                        (when (fx> tot-acc 0)
                          (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 4 tot-acc))
                        (vector out-vec ms.wave-bytes))))))))))))))

(implement WaveActuatorIface metal-span-session
  (exec-coalesced-wave! %metal-exec-coalesced-wave!))

(implement BatchedWaveActuatorIface metal-span-session
  (exec-batched-mcone-wave! %metal-exec-batched-mcone-wave!))

(def (metal-span-session-wave-actuator (sess : metal-span-session))
  (WaveActuatorIface sess))

(def (metal-span-session-batched-actuator (sess : metal-span-session))
  (BatchedWaveActuatorIface sess))

(def (metal-span-session-decode-piece-fn (sess : metal-span-session)) => :procedure
  (let ((tok (metal-span-session-tok sess)))
    (lambda (tid)
      (if (and (fixnum? tid) (fx>= tid 0))
        (:- (c-kont-tok-decode-piece tok tid) :string)
        ""))))

;; ============================================================================
;; 4. Exact-Once Zero-Leak Open / Close & Live Server Session Factory
;; ============================================================================

(def (close-metal-span-session! sess) => :void
  (when (metal-span-session? sess)
    (using (ms sess :- metal-span-session)
      (when (fx= (atomic-fxbox-swap! ms.closed-b 1 (memory-order acquire-release)) 0)
        (let ((rel-cnt 0))
          ;; RT-121a: Acquire `ms.sess-mu` so NO in-flight GPU wave can race
          ;; `emmu-seq-release-all!` on `ms.base-seq` or `ms.hole-cursors`!
          (with-owned-mutex-wait ms.sess-mu
            (with-catch
              void
              (lambda ()
                (%session-run-quantum!
                  ms
                  (lambda ()
                    (hash-for-each
                      (lambda (_k hc)
                        (when (and (metal-hole-cursor? hc) (metal-hole-cursor-seq hc))
                          (emmu-seq-release-all! (metal-hole-cursor-seq hc))
                          (set! (metal-hole-cursor-seq hc) #f)
                          (set! rel-cnt (fx+ rel-cnt 1))))
                      ms.hole-cursors)
                    (hash-clear! ms.hole-cursors)
                    (when ms.base-seq
                      (emmu-seq-release-all! ms.base-seq)
                      (set! ms.base-seq #f)
                      (set! rel-cnt (fx+ rel-cnt 1)))
                    #t)))))
          (when (fx> rel-cnt 0)
            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 8 rel-cnt))
          (when (and ms.vm-registered? (server-state? ms.server-opt))
            (set! ms.vm-registered? #f)
            (vm-unregister-active! (:- ms.server-opt server-state)))))))
  (void))

(def (%open-metal-span-session-core! server-opt model engine arena bctx tok
                                     (prompt-str : :string)
                                     (max-batch : :fixnum)
                                     (max-seq-len : :fixnum)
                                     (prefill-chunk : :fixnum)
                                     (det-gemm : :fixnum)
                                     (direct? : :boolean)
                                     (cdfa-opt #f)
                                     (fg-opt #f)
                                     (track-id : :symbol := 'primary-gen))
  (let ((budget (residency-wave-guard-snapshot-budget #f #f #f fg-opt track-id)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin
        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
        #f)
      (let* ((pvec (:- (c-kont-tok-encode-vector tok prompt-str) :vector))
             (plen (vector-length pvec)))
        (if (or (fx<= plen 0) (fx>= plen max-seq-len))
          #f
          (let* ((vm-reg? (and (not direct?) (server-state? server-opt)))
                 (_       (when vm-reg? (vm-register-active! (:- server-opt server-state))))
                 (eos     (:- (c-kont-tok-eos-id tok) :fixnum))
                 (wbytes  (max 1048576 (c-kont-model-mmap-bytes model)))
                 (max-h   8)
                 (stride  17)
                 (sess    (make-metal-span-session
                            server-opt model engine arena bctx tok
                            max-batch max-seq-len prefill-chunk det-gemm eos wbytes
                            fg-opt track-id direct? vm-reg?
                            (vector->list pvec)
                            (:- (vector-ref pvec (fx- plen 1)) :fixnum)
                            #f (fx- plen 1) (:- (vector-ref pvec (fx- plen 1)) :fixnum) 0
                            cdfa-opt (if cdfa-opt 0 -1)
                            (make-hash-table-eq)
                            (make-mutex 'metal-span-session)
                            (make-atomic-fxbox 0)
                            (make-s32vector (fx* max-h stride) -1)
                            (make-u32vector max-h 0)
                            (make-u32vector max-h 0)
                            (make-u64vector (fx* max-h stride) 0)
                            (make-f64vector (fx* max-h stride) 0.0)
                            (make-s32vector (fx* max-h stride) 0)
                            (make-s32vector (fx* max-h stride 20) 0)
                            (make-f64vector (fx* max-h stride 20) 0.0)
                            stride))
                 (ok? #f))
            (with-cleanup-fast
              (unless ok? (close-metal-span-session! sess))
              (let* ((tpb      (fxmax 1 (c-kont-model-tokens-per-block model)))
                     (max-blks (fxmax 1 (fxquotient (fx+ max-seq-len tpb -1) tpb)))
                     (seq      (%session-run-quantum! sess (lambda () (emmu-seq-create arena max-blks)))))
                (when seq
                  (set! (metal-span-session-base-seq sess) seq)
                  (when (or (fx<= plen 1)
                            (%session-prefill-tokens! sess seq pvec 0 (fx- plen 1)))
                    (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 0 1)
                    (set! ok? #t)))))
            (if ok? sess #f)))))))

(def (open-direct-metal-span-session! model engine arena bctx tok
                                      (prompt-str : :string)
                                      (max-batch : :fixnum := 64)
                                      (max-seq-len : :fixnum := 2048)
                                      (prefill-chunk : :fixnum := 64)
                                      (det-gemm : :fixnum := 1)
                                      (cdfa-opt #f)
                                      (fg-opt #f)
                                      (track-id : :symbol := 'primary-gen))
  (%open-metal-span-session-core!
    #f model engine arena bctx tok prompt-str
    max-batch max-seq-len prefill-chunk det-gemm #t cdfa-opt fg-opt track-id))

(def (open-server-metal-span-session! (st : server-state)
                                      (prompt-str : :string)
                                      (direct? : :boolean := #f)
                                      (cdfa-opt #f)
                                      (fg-opt #f)
                                      (track-id : :symbol := 'primary-gen))
  (using (s st :- server-state)
    (%open-metal-span-session-core!
      st s.model s.engine s.arena s.bctx s.tok prompt-str
      (fxmax 16 s.max-batch) s.max-seq-len s.prefill-chunk s.deterministic-gemm
      direct? cdfa-opt fg-opt track-id)))

(def (with-direct-metal-span-session model engine arena bctx tok
                                     (prompt-str : :string)
                                     (proc : :procedure)
                                     (max-batch : :fixnum := 64)
                                     (max-seq-len : :fixnum := 2048)
                                     (prefill-chunk : :fixnum := 64)
                                     (det-gemm : :fixnum := 1)
                                     (cdfa-opt #f)
                                     (fg-opt #f)
                                     (track-id : :symbol := 'primary-gen))
  (let ((sess (open-direct-metal-span-session!
                model engine arena bctx tok prompt-str
                max-batch max-seq-len prefill-chunk det-gemm cdfa-opt fg-opt track-id)))
    (if (not sess)
      #f
      (with-cleanup-fast
        (close-metal-span-session! sess)
        (proc sess)))))

(def (with-server-metal-span-session (st : server-state)
                                     (prompt-str : :string)
                                     (proc : :procedure)
                                     (direct? : :boolean := #f)
                                     (cdfa-opt #f)
                                     (fg-opt #f)
                                     (track-id : :symbol := 'primary-gen))
  (let ((sess (open-server-metal-span-session! st prompt-str direct? cdfa-opt fg-opt track-id)))
    (if (not sess)
      #f
      (with-cleanup-fast
        (close-metal-span-session! sess)
        (proc sess)))))

;; Lazy session-opener callback for `try-serve-openai-span-fast-path!`:
;; guarantees Tier 0 & Tier 1 hits NEVER allocate KV blocks or run prefill;
;; only Tier 2/3 misses invoke this opener and run `proc` under `with-cleanup-fast`.
(def (make-server-metal-span-session-opener (st : server-state)
                                            (direct? : :boolean := #f)
                                            (cdfa-opt #f)
                                            (fg-opt #f)
                                            (track-id : :symbol := 'primary-gen))
  => :procedure
  (lambda ((prompt-str : :string) (proc : :procedure))
    (with-server-metal-span-session st prompt-str proc direct? cdfa-opt fg-opt track-id)))

;; ============================================================================
;; 5. Reference 1-Token Sequential Greedy Baseline (For Live 0-ULP Verification)
;; ============================================================================

;; Executes strict 1-token-at-a-time greedy Metal decoding on `(model, engine, arena, bctx, tok)`
;; and returns `(values output-text token-ids-list decode-waves wall-ms)`.
(def (run-metal-sequential-greedy-baseline! model engine arena bctx tok
                                            (prompt-str : :string)
                                            (max-tokens : :fixnum)
                                            (max-seq-len : :fixnum := 2048)
                                            (det-gemm : :fixnum := 1))
  (let* ((t0   (time->seconds (current-time)))
         (pvec (:- (c-kont-tok-encode-vector tok prompt-str) :vector))
         (plen (vector-length pvec))
         (eos      (:- (c-kont-tok-eos-id tok) :fixnum))
         (tpb      (fxmax 1 (c-kont-model-tokens-per-block model)))
         (max-blks (fxmax 1 (fxquotient (fx+ max-seq-len tpb -1) tpb)))
         (seq      (emmu-seq-create arena max-blks)))
    (unless seq (error "run-metal-sequential-greedy-baseline!: emmu-seq-create failed"))
    (with-cleanup-fast
      (emmu-seq-release-all! seq)
      (let ((exec1!
             (lambda (lm)
               (if (fx> (c-kont-engine-supports-async-pipeline engine) 0)
                 (let ((tkt (c-kont-engine-batch-submit-async engine bctx det-gemm lm)))
                   (if tkt (c-kont-engine-batch-await engine tkt bctx) -1))
                 (c-kont-engine-batch-exec engine bctx det-gemm lm)))))
        ;; Prefill [0 .. plen-2]
        (let pf ((pos 0 :- :fixnum))
          (when (fx< pos (fx- plen 1))
            (let ((hi (fxmin (fx- plen 1) (fx+ pos 64))))
              (c-kont-batch-reset bctx)
              (let push ((i pos :- :fixnum))
                (when (fx< i hi)
                  (c-kont-batch-push-unmasked bctx seq i (vector-ref pvec i))
                  (push (fx+ i 1))))
              (exec1! 0)
              (pf hi))))
        (let ((t-dec0 (time->seconds (current-time))))
          (let lp ((step 0 :- :fixnum)
                   (pos (fx- plen 1) :- :fixnum)
                   (in-tok (:- (vector-ref pvec (fx- plen 1)) :fixnum) :- :fixnum)
                   (ids-rev '())
                   (parts-rev '()))
            (if (or (fx>= step max-tokens) (fx>= pos max-seq-len))
              (values (apply string-append (reverse parts-rev))
                      (reverse ids-rev)
                      step
                      (* (- (time->seconds (current-time)) t-dec0) 1000.0)
                      (* (- (time->seconds (current-time)) t0) 1000.0))
              (begin
                (c-kont-batch-reset bctx)
                (c-kont-batch-push-unmasked bctx seq pos in-tok)
                (exec1! 1)
                (let ((nt (:- (c-kont-batch-result-token bctx 0) :fixnum)))
                  (if (or (fx< nt 0) (and (fx>= eos 0) (fx= nt eos)))
                    (values (apply string-append (reverse parts-rev))
                            (reverse ids-rev)
                            (fx+ step 1)
                            (* (- (time->seconds (current-time)) t-dec0) 1000.0)
                            (* (- (time->seconds (current-time)) t0) 1000.0))
                    (let ((piece (:- (c-kont-tok-decode-piece tok nt) :string)))
                      (lp (fx+ step 1) (fx+ pos 1) nt
                          (cons nt ids-rev) (cons piece parts-rev)))))))))))))
