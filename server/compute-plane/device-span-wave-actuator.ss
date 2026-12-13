;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/compute-plane/device-span-wave-actuator
;;; Feature:   Platform-Agnostic Device Span (`DeviceSpanSessionIface`,
;;;            `WaveActuatorIface`) and Space-Like M-Cone (`BatchedWaveActuatorIface`)
;;;            Continuation Actuator bridging live accelerator/CPU engines with:
;;;              1. `ResidencyWaveGuard` RAII primary-gen wave borrows, pressure
;;;                 clamping + VSync pacing, and fail-closed critical denial;
;;;              2. Cooperative `vm-run-quantum!` mutual exclusion against
;;;                 `scheduler-loop!` in live server mode, plus direct mode for
;;;                 standalone E2E runs;
;;;              3. 0-ULP exact greedy coalesced verification parity for both
;;;                 paged-KV and hybrid decoupled-SSM models;
;;;              4. Exact-once zero-leak `with-cleanup-fast` KV & hole COW fork
;;;                 reclamation;
;;;              5. 128B `still`-slab Prometheus collector
;;;                 `DeviceSpanActuatorCollector.`.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/decode/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/continuation-plane/continuation-vm-spec
        :tao3k/kontinuum/server/compute-plane/spec-verify
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor)

(export
  ;; 1. Platform-Agnostic Device Span Session Protocol (`:std/interface`)
  (interface-out DeviceSpanSessionIface)

  ;; 2. 128B `still`-Slab Device Span Telemetry
  default-device-span-actuator-telemetry-sink
  DeviceSpanActuatorCollector.
  reset-device-span-actuator-telemetry!
  device-span-actuator-telemetry-snapshot
  device-span-actuator-telemetry-hash

  ;; 3. Device Span & M-Cone Session (`DeviceSpanSessionIface` + `WaveActuatorIface` + `BatchedWaveActuatorIface`)
  (struct-out device-span-session)
  device-span-session-wave-actuator
  device-span-session-batched-actuator
  device-span-session-prompt-tokens
  device-span-session-first-tok
  device-span-session-decode-piece-fn
  device-span-session-eos-id
  open-direct-device-span-session!
  open-server-device-span-session!
  close-device-span-session!
  with-direct-device-span-session
  with-server-device-span-session
  make-server-device-span-session-opener

  ;; 4. Reference 1-Token Sequential Greedy Baseline (For Live 0-ULP Parity Checks)
  run-device-sequential-greedy-baseline!)

;; ============================================================================
;; 1. Platform-Agnostic Device Span Session Protocol
;; ============================================================================
;; Decouples HTTP serving (`server/http-plane/`) from any concrete compute
;; backend (Apple Silicon, CUDA, ROCm, Ascend, Vulkan, CPU).

(interface DeviceSpanSessionIface
  (prompt-tokens)
  (first-token)
  (eos-ids)
  (decode-piece-fn)
  (wave-actuator)
  (batched-actuator))

;; ============================================================================
;; 2. 128B `still`-Slab Device Span Telemetry
;; ============================================================================

;; Slots:
;;   0=sessions-opened       1=waves-executed       2=tokens-verified
;;   3=drafts-proposed       4=drafts-accepted      5=sync-tokens-flushed
;;   6=mcone-holes-batched   7=residency-denials    8=cow-slabs-released
;;   9=prefill-tokens       10=wave-errors         11=prefix-anchor-hits
;;  12=prefix-tokens-saved  13=prefix-evictions
(def default-device-span-actuator-telemetry-sink
  (make-still-telemetry-sink
    16
    '(device-span-sessions-opened
      device-span-waves-executed
      device-span-tokens-verified
      device-span-drafts-proposed
      device-span-drafts-accepted
      device-span-sync-tokens-flushed
      device-span-mcone-holes-batched
      device-span-residency-denials
      device-span-cow-slabs-released
      device-span-prefill-tokens
      device-span-wave-errors
      device-span-prefix-anchor-hits
      device-span-prefix-tokens-saved
      device-span-prefix-evictions)))

(.def (DeviceSpanActuatorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'device-span-actuator-telemetry
  implementation-name: 'still-slab-backed-device-span-actuator-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-device-span-actuator-telemetry-sink)

(def (reset-device-span-actuator-telemetry!) => :void
  (telemetry-sink-reset! default-device-span-actuator-telemetry-sink)
  (void))

(def (%ds-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-device-span-actuator-telemetry-sink idx)))
    s))

(def (device-span-actuator-telemetry-snapshot) => :list
  (let* ((waves (%ds-slot 1))
         (toks  (%ds-slot 2))
         (prop  (%ds-slot 3))
         (acc   (%ds-slot 4))
         (tpw-x100 (if (fx> waves 0) (fxquotient (fx* toks 100) waves) 0))
         (acc-pct  (if (fx> prop 0)  (fxquotient (fx* acc 100) prop) 0)))
    `((sessions-opened         . ,(%ds-slot 0))
      (waves-executed          . ,waves)
      (tokens-verified         . ,toks)
      (tokens-per-wave-x100    . ,tpw-x100)
      (drafts-proposed         . ,prop)
      (drafts-accepted         . ,acc)
      (draft-accept-pct        . ,acc-pct)
      (sync-tokens-flushed     . ,(%ds-slot 5))
      (mcone-holes-batched     . ,(%ds-slot 6))
      (residency-denials       . ,(%ds-slot 7))
      (cow-slabs-released      . ,(%ds-slot 8))
      (prefill-tokens          . ,(%ds-slot 9))
      (wave-errors             . ,(%ds-slot 10))
      (prefix-anchor-hits      . ,(%ds-slot 11))
      (prefix-tokens-saved     . ,(%ds-slot 12))
      (prefix-evictions        . ,(%ds-slot 13)))))

(def (device-span-actuator-telemetry-hash)
  (let ((s (device-span-actuator-telemetry-snapshot)))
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
;; 3. Device Span & M-Cone Session Record
;; ============================================================================

;; Per-hole COW cursor for space-like M-Cone batched device execution.
(defstruct device-hole-cursor
  ((seq         : :t)
   (cur-pos     : :fixnum)
   (pending-tok : :fixnum)
   (dec-step    : :fixnum))
  final: #t)

(defstruct device-span-session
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
   (hole-cursors   : :t)       ;; hash-table: hole-id -> device-hole-cursor
   (sess-mu        : AtomicBox)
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

(def (%session-await-fn (sess : device-span-session))
  (using (ds sess :- device-span-session)
    (if (server-state? ds.server-opt)
      (lambda (tkt bc)
        (await-engine-ticket-coop! (:- ds.server-opt server-state) tkt bc))
      (lambda (tkt bc)
        (c-kont-engine-batch-await ds.engine tkt bc)))))

(def (%session-run-quantum! (sess : device-span-session) (thunk : :procedure))
  (using (ds sess :- device-span-session)
    (if (and (not ds.direct?) (server-state? ds.server-opt))
      (vm-run-quantum! (:- ds.server-opt server-state) #f thunk)
      (thunk))))

(def (%session-exec-bctx! (sess : device-span-session) (logits-mode : :fixnum)) => :fixnum
  (using (ds sess :- device-span-session)
    (if (fx> (c-kont-engine-supports-async-pipeline ds.engine) 0)
      (let ((tkt (c-kont-engine-batch-submit-async ds.engine ds.bctx ds.det-gemm logits-mode)))
        (if tkt
          (:- ((%session-await-fn sess) tkt ds.bctx) :fixnum)
          -1))
      (:- (c-kont-engine-batch-exec ds.engine ds.bctx ds.det-gemm logits-mode) :fixnum))))

(def (%session-prefill-tokens! (sess : device-span-session)
                               (seq : :t)
                               (pvec : :vector)
                               (start-pos : :fixnum)
                               (end-pos : :fixnum)) => :boolean
  (using (ds sess :- device-span-session)
    (let ((chunk (fxmax 1 (fxmin 64 (fxmin ds.prefill-chunk ds.max-batch)))))
      (let lp ((pos start-pos :- :fixnum)) => :boolean
        (cond
         ((fx>= pos end-pos) #t)
         ((and (not ds.direct?) (server-shutting-down?)) #f)
         (else
          (let* ((hi  (fxmin end-pos (fx+ pos chunk)))
                 (cnt (fx- hi pos))
                 (rc  (residency-wave-guard-execute!
                        (lambda ()
                          (%session-run-quantum!
                            sess
                            (lambda ()
                              (c-kont-batch-reset ds.bctx)
                              (let push ((i pos :- :fixnum))
                                (when (fx< i hi)
                                  (c-kont-batch-push-unmasked ds.bctx seq i (vector-ref pvec i))
                                  (push (fx+ i 1))))
                              (%session-exec-bctx! sess 0))))
                        (lambda (_deny)
                          (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
                          -99)
                        ds.fg-opt ds.track-id)))
            (if (fx= (:- rc :fixnum) cnt)
              (begin
                (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 9 cnt)
                (lp hi))
              #f))))))))

(def (%session-advance-dfa! (ds : device-span-session) (tid : :fixnum)) => :void
  (when (and ds.cdfa-opt (fx>= ds.dfa-state 0) (fx>= tid 0))
    (let ((ns (:- (emmu-dfa-step-token ds.cdfa-opt ds.tok ds.dfa-state tid) :fixnum)))
      (when (fx>= ns 0)
        (set! ds.dfa-state ns))))
  (void))

;; Flush DFA-forced tokens (`sync-s32[0..sync-n-1]`) into `seq` with
;; `logits-mode = 0` (no lm_head matmul), chunked strictly by `ds.max-batch`,
;; advancing `cur-pos` by `sync-n` and updating `pending-tok`.
(def (%session-flush-sync-span! (sess : device-span-session)
                                (sync-s32 : :s32vector)
                                (sync-n : :fixnum)) => :boolean
  (using (ds sess :- device-span-session)
    (let ((eff-n (fxmin (fxmax 0 sync-n) (s32vector-length sync-s32))))
      (if (fx<= eff-n 0)
        #t
        (let ((need-end (fx+ ds.cur-pos eff-n))
              (chunk    (fxmax 1 ds.max-batch)))
          (if (fx>= need-end ds.max-seq-len)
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
                                    (c-kont-batch-reset ds.bctx)
                                    (c-kont-batch-push-unmasked ds.bctx ds.base-seq ds.cur-pos ds.pending-tok)
                                    (let lp ((i 0 :- :fixnum))
                                      (when (fx< i (fx- cnt 1))
                                        (c-kont-batch-push-unmasked
                                          ds.bctx ds.base-seq
                                          (fx+ ds.cur-pos 1 i)
                                          (s32vector-ref sync-s32 (fx+ off i)))
                                        (lp (fx+ i 1))))
                                    (%session-exec-bctx! sess 0))))
                              (lambda (_deny)
                                (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
                                -99)
                              ds.fg-opt ds.track-id)))
                  (if (fx= (:- rc :fixnum) cnt)
                    (begin
                      (let dlp ((i 0 :- :fixnum))
                        (when (fx< i cnt)
                          (%session-advance-dfa! ds (s32vector-ref sync-s32 (fx+ off i)))
                          (dlp (fx+ i 1))))
                      (set! ds.cur-pos (fx+ ds.cur-pos cnt))
                      (set! ds.pending-tok (s32vector-ref sync-s32 (fx+ off cnt -1)))
                      (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 5 cnt)
                      (lp-c (fx+ off cnt)))
                    #f))))))))))

;; ============================================================================
;; 4. `WaveActuatorIface`, `BatchedWaveActuatorIface`, `DeviceSpanSessionIface`
;; ============================================================================

(def (%device-exec-coalesced-wave! (self : device-span-session)
                                   sync-s32 sync-n draft-s32 draft-n _mcde-ok?)
  (using (ds self :- device-span-session)
    (if (not (fx= (atomic-fxbox-ref ds.closed-b (memory-order acquire)) 0))
      (vector 0 -1 0 #f 0)
      (with-completion-fifo-gate ds.sess-mu
        ;; Re-verify closed & base-seq inside `ds.sess-mu` to prevent UAF TOCTOU.
        (if (or (not (fx= (atomic-fxbox-ref ds.closed-b (memory-order acquire)) 0))
                (not ds.base-seq))
          (vector 0 -1 0 #f 0)
          (let* ((sn     (fxmax 0 (:- sync-n :fixnum)))
                 (dn     (fxmax 0 (:- draft-n :fixnum)))
                 (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 dn) #f ds.fg-opt ds.track-id)))
          (if (not (residency-wave-budget-admit-gpu-wave? budget))
            (begin
              (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
              (vector 0 -1 0 #f 0))
            (if (and (fx> sn 0) (not (%session-flush-sync-span! ds (:- sync-s32 :s32vector) sn)))
              (begin
                (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 10 1)
                (vector 0 -1 0 #f 0))
              (let* ((seq-rem  (fxmax 0 (fx- ds.max-seq-len 1 ds.cur-pos)))
                     (bat-cap  (fxmax 0 (fx- (fxmin ds.max-batch (fx- ds.out-stride 1)) 1)))
                     (eff-dn   (fxmin dn (fxmin (residency-wave-budget-max-gamma budget)
                                                (fxmin seq-rem bat-cap)))))
                (if (fx>= ds.cur-pos ds.max-seq-len)
                  (vector 0 ds.eos-id 0 #f 0)
                  (let* ((dvec  (if (and (fx> eff-dn 0) (s32vector? draft-s32))
                                  (:- draft-s32 :s32vector)
                                  '#s32()))
                         (desc  (vector ds.base-seq ds.cur-pos ds.pending-tok
                                        dvec 0 eff-dn
                                        #f ds.cdfa-opt ds.dfa-state
                                        '() #f #f ds.dec-step))
                         (descs (vector desc))
                         (rc    (residency-wave-guard-execute!
                                  (lambda ()
                                    (%session-run-quantum!
                                      ds
                                      (lambda ()
                                        (actor-exec-spec-wave-core!
                                          ds.engine ds.model ds.bctx ds.tok
                                          ds.max-batch ds.max-seq-len
                                          (%session-await-fn ds)
                                          descs ds.eos-id ds.det-gemm #f
                                          ds.out-stride ds.out-toks ds.out-cnts ds.out-eff-w
                                          ds.out-hashes ds.out-clps ds.out-tcnts
                                          ds.out-tids ds.out-tlps 1))))
                                  (lambda (_deny)
                                    (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
                                    -99)
                                  ds.fg-opt ds.track-id)))
                    (if (not (fx= (:- rc :fixnum) 1))
                      (begin
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 10 1)
                        (vector 0 -1 0 #f 0))
                      (let* ((cnt       (fxmax 1 (:- (u32vector-ref ds.out-cnts 0) :fixnum)))
                             (acc-draft (fxmax 0 (fx- cnt 1)))
                             (bonus-tok (s32vector-ref ds.out-toks acc-draft)))
                        (when ds.cdfa-opt
                          (let dlp ((i 0 :- :fixnum))
                            (when (fx< i cnt)
                              (%session-advance-dfa! ds (s32vector-ref ds.out-toks i))
                              (dlp (fx+ i 1)))))
                        (set! ds.cur-pos (fx+ ds.cur-pos cnt))
                        (set! ds.pending-tok bonus-tok)
                        (set! ds.dec-step (fx+ ds.dec-step cnt))
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 1 1)
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 2 cnt)
                        (when (fx> eff-dn 0)
                          (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 3 eff-dn))
                        (when (fx> acc-draft 0)
                          (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 4 acc-draft))
                        (vector acc-draft bonus-tok (if (fx> acc-draft 0) 60 220) #f ds.wave-bytes))))))))))))))

(def (%session-ensure-hole-cursor! (ds : device-span-session) (hid : :fixnum))
  (let ((existing (hash-get ds.hole-cursors hid)))
    (if (device-hole-cursor? existing)
      existing
      (let ((forked (emmu-seq-fork ds.base-seq)))
        (if (not forked)
          #f
          (let ((hc (make-device-hole-cursor forked ds.cur-pos ds.pending-tok 0)))
            (hash-put! ds.hole-cursors hid hc)
            hc))))))

;; Coalesced space-like M-Cone batched device wave across `bn` parked holes:
;; forks O(1) COW sequences from `base-seq` and executes all active holes
;; in one batched speculative verification wave.
(def (%device-exec-batched-mcone-wave! (self : device-span-session)
                                       hole-ids _sync-vecs _sync-lens
                                       draft-vecs draft-lens _cone-masks batch-n _mcde-flags)
  (using (ds self :- device-span-session)
    (let ((bn (fxmax 0 (:- batch-n :fixnum))))
      (if (or (fx<= bn 0)
              (not (fx= (atomic-fxbox-ref ds.closed-b (memory-order acquire)) 0)))
        (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
        (with-completion-fifo-gate ds.sess-mu
          (if (or (not (fx= (atomic-fxbox-ref ds.closed-b (memory-order acquire)) 0))
                  (not ds.base-seq)
                  (not (s32vector? hole-ids))
                  (not (s32vector? draft-lens))
                  (not (vector? draft-vecs)))
            (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
            (let* ((budget (residency-wave-guard-snapshot-budget bn #f #f ds.fg-opt ds.track-id))
                   (cap-h  (fxmin bn
                                  (fxmin (residency-wave-budget-max-holes budget)
                                         (fxmin (u32vector-length ds.out-cnts)
                                                (fxmin (s32vector-length (:- hole-ids :s32vector))
                                                       (fxmin (s32vector-length (:- draft-lens :s32vector))
                                                              (vector-length (:- draft-vecs :vector))))))))
                 (cap-g  (fxmin (residency-wave-budget-max-gamma budget)
                                (fxmax 0 (fx- ds.out-stride 1)))))
            (if (or (not (residency-wave-budget-admit-gpu-wave? budget))
                    (fx<= cap-h 0))
              (begin
                (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
                (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))
              (let* ((out-vec  (make-vector bn (vector 0 -1 0 #f 1000 200 100)))
                     (descs    (make-vector cap-h #f))
                     (cursors  (make-vector cap-h #f))
                     (stage-ok? #t))
                (let prep ((i 0 :- :fixnum))
                  (when (and stage-ok? (fx< i cap-h))
                    (let* ((hid (s32vector-ref (:- hole-ids :s32vector) i))
                           (hc  (%session-ensure-hole-cursor! ds hid)))
                      (if (not (device-hole-cursor? hc))
                        (set! stage-ok? #f)
                        (using (c hc :- device-hole-cursor)
                          (let* ((raw-dl (s32vector-ref (:- draft-lens :s32vector) i))
                                 (dv-raw (vector-ref (:- draft-vecs :vector) i))
                                 (seq-rm (fxmax 0 (fx- ds.max-seq-len 1 c.cur-pos)))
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
                                  ds
                                  (lambda ()
                                    (actor-exec-spec-wave-core!
                                      ds.engine ds.model ds.bctx ds.tok
                                      ds.max-batch ds.max-seq-len
                                      (%session-await-fn ds)
                                      descs ds.eos-id ds.det-gemm #f
                                      ds.out-stride ds.out-toks ds.out-cnts ds.out-eff-w
                                      ds.out-hashes ds.out-clps ds.out-tcnts
                                      ds.out-tids ds.out-tlps 1))))
                              (lambda (_deny)
                                (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
                                -99)
                              ds.fg-opt ds.track-id)))
                    (if (not (fx= (:- rc :fixnum) cap-h))
                      (begin
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 10 1)
                        (vector out-vec 0))
                      (let ((tot-toks 0) (tot-acc 0))
                        (let unpack ((i 0 :- :fixnum))
                          (when (fx< i cap-h)
                            (let* ((c    (:- (vector-ref cursors i) device-hole-cursor))
                                   (base (fx* i ds.out-stride))
                                   (cnt  (fxmax 1 (:- (u32vector-ref ds.out-cnts i) :fixnum)))
                                   (acc  (fxmax 0 (fx- cnt 1)))
                                   (btok (s32vector-ref ds.out-toks (fx+ base acc))))
                              (set! (device-hole-cursor-cur-pos c) (fx+ (device-hole-cursor-cur-pos c) cnt))
                              (set! (device-hole-cursor-pending-tok c) btok)
                              (set! (device-hole-cursor-dec-step c) (fx+ (device-hole-cursor-dec-step c) cnt))
                              (set! tot-toks (fx+ tot-toks cnt))
                              (set! tot-acc  (fx+ tot-acc acc))
                              (vector-set! out-vec i (vector acc btok 120 #f 1000 200 100)))
                            (unpack (fx+ i 1))))
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 1 1)
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 2 tot-toks)
                        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 6 cap-h)
                        (when (fx> tot-acc 0)
                          (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 4 tot-acc))
                        (vector out-vec ds.wave-bytes))))))))))))))

(implement WaveActuatorIface device-span-session
  (exec-coalesced-wave! %device-exec-coalesced-wave!))

(implement BatchedWaveActuatorIface device-span-session
  (exec-batched-mcone-wave! %device-exec-batched-mcone-wave!))

(def (device-span-session-wave-actuator (sess : device-span-session))
  (WaveActuatorIface sess))

(def (device-span-session-batched-actuator (sess : device-span-session))
  (BatchedWaveActuatorIface sess))

(def (device-span-session-decode-piece-fn (sess : device-span-session)) => :procedure
  (let ((tok (device-span-session-tok sess)))
    (lambda (tid)
      (if (and (fixnum? tid) (fx>= tid 0))
        (:- (c-kont-tok-decode-piece tok tid) :string)
        ""))))

(def (%ds-eos-ids (sess : device-span-session)) => :list
  (list (device-span-session-eos-id sess)))

(implement DeviceSpanSessionIface device-span-session
  (prompt-tokens    device-span-session-prompt-tokens)
  (first-token      device-span-session-first-tok)
  (eos-ids          %ds-eos-ids)
  (decode-piece-fn  device-span-session-decode-piece-fn)
  (wave-actuator    device-span-session-wave-actuator)
  (batched-actuator device-span-session-batched-actuator))

;; ============================================================================
;; 5. Exact-Once Zero-Leak Open / Close & Live Server Session Factory
;; ============================================================================

(def (close-device-span-session! sess) => :void
  (when (device-span-session? sess)
    (using (ds sess :- device-span-session)
      (when (fx= (atomic-fxbox-swap! ds.closed-b 1 (memory-order acquire-release)) 0)
        (let ((rel-cnt 0))
          ;; Acquire `ds.sess-mu` so no in-flight wave races sequence reclamation.
          (with-completion-fifo-gate ds.sess-mu
            (with-catch
              void
              (lambda ()
                (%session-run-quantum!
                  ds
                  (lambda ()
                    (hash-for-each
                      (lambda (_k hc)
                        (when (and (device-hole-cursor? hc) (device-hole-cursor-seq hc))
                          (emmu-seq-release-all! (device-hole-cursor-seq hc))
                          (set! (device-hole-cursor-seq hc) #f)
                          (set! rel-cnt (fx+ rel-cnt 1))))
                      ds.hole-cursors)
                    (hash-clear! ds.hole-cursors)
                    (when ds.base-seq
                      (emmu-seq-release-all! ds.base-seq)
                      (set! ds.base-seq #f)
                      (set! rel-cnt (fx+ rel-cnt 1)))
                    #t)))))
          (when (fx> rel-cnt 0)
            (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 8 rel-cnt))
          (when (and ds.vm-registered? (server-state? ds.server-opt))
            (set! ds.vm-registered? #f)
            (vm-unregister-active! (:- ds.server-opt server-state)))))))
  (void))

(def (%open-device-span-session-core! server-opt model engine arena bctx tok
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
        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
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
                 (sess    (make-device-span-session
                            server-opt model engine arena bctx tok
                            max-batch max-seq-len prefill-chunk det-gemm eos wbytes
                            fg-opt track-id direct? vm-reg?
                            (vector->list pvec)
                            (:- (vector-ref pvec (fx- plen 1)) :fixnum)
                            #f (fx- plen 1) (:- (vector-ref pvec (fx- plen 1)) :fixnum) 0
                            cdfa-opt (if cdfa-opt 0 -1)
                            (make-hash-table-eq)
                            (make-completion-fifo-gate 'device-span-session)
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
              (unless ok? (close-device-span-session! sess))
              (let* ((tpb      (fxmax 1 (c-kont-model-tokens-per-block model)))
                     (max-blks (fxmax 1 (fxquotient (fx+ max-seq-len tpb -1) tpb)))
                     (seq      (%session-run-quantum! sess (lambda () (emmu-seq-create arena max-blks)))))
                (when seq
                  (set! (device-span-session-base-seq sess) seq)
                  (when (or (fx<= plen 1)
                            (%session-prefill-tokens! sess seq pvec 0 (fx- plen 1)))
                    (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 0 1)
                    (set! ok? #t)))))
            (if ok? sess #f)))))))

(def (open-direct-device-span-session! model engine arena bctx tok
                                       (prompt-str : :string)
                                       (max-batch : :fixnum := 64)
                                       (max-seq-len : :fixnum := 2048)
                                       (prefill-chunk : :fixnum := 64)
                                       (det-gemm : :fixnum := 1)
                                       (cdfa-opt #f)
                                       (fg-opt #f)
                                       (track-id : :symbol := 'primary-gen))
  (%open-device-span-session-core!
    #f model engine arena bctx tok prompt-str
    max-batch max-seq-len prefill-chunk det-gemm #t cdfa-opt fg-opt track-id))

(def (open-server-device-span-session! (st : server-state)
                                       (prompt-str : :string)
                                       (direct? : :boolean := #f)
                                       (cdfa-opt #f)
                                       (fg-opt #f)
                                       (track-id : :symbol := 'primary-gen))
  (using (s st :- server-state)
    (%open-device-span-session-core!
      st s.model s.engine s.arena s.bctx s.tok prompt-str
      (fxmax 16 s.max-batch) s.max-seq-len s.prefill-chunk s.deterministic-gemm
      direct? cdfa-opt fg-opt track-id)))

(def (with-direct-device-span-session model engine arena bctx tok
                                      (prompt-str : :string)
                                      (proc : :procedure)
                                      (max-batch : :fixnum := 64)
                                      (max-seq-len : :fixnum := 2048)
                                      (prefill-chunk : :fixnum := 64)
                                      (det-gemm : :fixnum := 1)
                                      (cdfa-opt #f)
                                      (fg-opt #f)
                                      (track-id : :symbol := 'primary-gen))
  (let ((sess (open-direct-device-span-session!
                model engine arena bctx tok prompt-str
                max-batch max-seq-len prefill-chunk det-gemm cdfa-opt fg-opt track-id)))
    (if (not sess)
      #f
      (with-cleanup-fast
        (close-device-span-session! sess)
        (proc (DeviceSpanSessionIface sess))))))

(def (with-server-device-span-session (st : server-state)
                                      (prompt-str : :string)
                                      (proc : :procedure)
                                      (direct? : :boolean := #f)
                                      (cdfa-opt #f)
                                      (fg-opt #f)
                                      (track-id : :symbol := 'primary-gen))
  (let ((sess (open-server-device-span-session! st prompt-str direct? cdfa-opt fg-opt track-id)))
    (if (not sess)
      #f
      (with-cleanup-fast
        (close-device-span-session! sess)
        (proc (DeviceSpanSessionIface sess))))))

;; Lazy session-opener callback for `try-serve-openai-span-fast-path!`:
;; guarantees Tier 0 & Tier 1 hits never allocate KV blocks or run prefill;
;; only Tier 2/3 misses invoke this opener and run `proc` under `with-cleanup-fast`
;; receiving a platform-agnostic `DeviceSpanSessionIface` handle.
(def (make-server-device-span-session-opener (st : server-state)
                                             (direct? : :boolean := #f)
                                             (cdfa-opt #f)
                                             (fg-opt #f)
                                             (track-id : :symbol := 'primary-gen))
  => :procedure
  (lambda ((prompt-str : :string) (proc : :procedure))
    (with-server-device-span-session st prompt-str proc direct? cdfa-opt fg-opt track-id)))

;; ============================================================================
;; 6. Reference 1-Token Sequential Greedy Baseline (For Live 0-ULP Verification)
;; ============================================================================

;; Executes strict 1-token-at-a-time greedy decoding on `(model, engine, arena, bctx, tok)`
;; and returns `(values output-text token-ids-list decode-waves decode-ms wall-ms)`.
(def (run-device-sequential-greedy-baseline! model engine arena bctx tok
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
    (unless seq (error "run-device-sequential-greedy-baseline!: emmu-seq-create failed"))
    (with-cleanup-fast
      (emmu-seq-release-all! seq)
      (let ((exec1!
             (lambda (lm)
               (if (fx> (c-kont-engine-supports-async-pipeline engine) 0)
                 (let ((tkt (c-kont-engine-batch-submit-async engine bctx det-gemm lm)))
                   (if tkt (c-kont-engine-batch-await engine tkt bctx) -1))
                 (c-kont-engine-batch-exec engine bctx det-gemm lm)))))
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
