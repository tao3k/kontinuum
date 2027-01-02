;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/stratum-actuator
;;; Feature:   Portable Blind-Device `StratumWaveActuatorIface` Implementation
;;;
;;; Implements `StratumWaveActuatorIface` purely over the vendor-agnostic
;;; `gpu-program` + `graph-dispatch-encoder` + `emmu-kv/tree` + `decode-backend`
;;; substrate (zero backend-specific symbols, zero HTTP-plane imports):
;;;   - Pure-attention devices (`has-recurrent? = #f`): single coalesced
;;;     continuous-batching wave (`is_tree = 2`) up to 16 independent holes;
;;;   - Hybrid recurrent devices (`has-recurrent? = #t`): single coalesced
;;;     read-only star-branch tree wave (`is_tree = 1`, zero state blits)
;;;     up to 8 independent holes;
;;;   - Canonical inter-stratum reconcile prefill: batched chunks of up to 64
;;;     tokens (`run-lmhead = 0` on prefix chunks, `run-lmhead = 1` on final
;;;     chunk) advancing KV and recurrent state in exact canonical order.
;;;
;;; Strictly ZERO vendor names, ZERO HTTP imports, ZERO C/FFI imports,
;;; ZERO `Any`, ZERO raw locks.

(import :std/interface
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/wavefront-dispatch-mop
        :tao3k/kontinuum/runtime/wavefront/concurrent-batch-server
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/scheduler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/driver)

(export
  (struct-out device-stratum-actuator)
  device-stratum-tape-encoder
  device-reconcile-canonical-span!
  device-exec-parallel-mcone-wave!
  make-device-stratum-actuator-iface)

(def (device-stratum-tape-encoder prog (policy DispatchPolicy.))
  (let ((mk (lambda ()
              (new-graph-tape-encoder
                (gpu-prog-op-count prog)
                (lambda (idx out) (gpu-prog-read-op prog idx out))
                (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! prog lib fn sk ht tt hb b64))
                (lambda (tape nd mr) (gpu-prog-submit-tape! prog tape nd mr))
                (lambda (ws4) (gpu-prog-wave-state! prog ws4))
                policy
                (lambda () (gpu-prog-runtime-bufs prog))))))
    (if (eq? policy DispatchPolicy.)
      (or (gpu-prog-shared-tape-encoder! prog mk) (mk))
      (mk))))

;; ============================================================================
;; 1. Portable Batched Canonical Reconcile Prefill (`<= 64` tokens/chunk)
;; ============================================================================

(def (%device-sync-span-chunk! prog tenc (toks-s32 : :s32vector) (n : :fixnum)
                               (run-lmhead : :fixnum)) => :fixnum
  (if (or (fx<= n 0) (fx> n 64))
    -1
    (let* ((nops (gpu-prog-op-count prog))
           (p0   (gpu-prog-pos prog))
           (lm?  (not (fx= run-lmhead 0)))
           (outn (if lm? (make-s32vector n -1) #f))
           (st4  (make-u32vector 4 0))
           (rc0  (gpu-prog-begin-wave! prog toks-s32 n 0 #f))
           (tkt  (if (= rc0 0) (graph-tape-submit-range! tenc 0 nops n p0 run-lmhead 0) -1))
           (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
           (_rl  (gpu-prog-release-tickets! prog))
           (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog n run-lmhead 1 outn st4) -1)))
      (if (and (= rc2 0) (= (u32vector-ref st4 0) 0))
        (if lm? (s32vector-ref outn (fx- n 1)) 0)
        -1))))

;; Advances KV cache and hybrid recurrent state canonically across `toks-s32[0..n-toks)`.
;; Uses `N = 2` double-buffered async ticket pipelining (`gpu-prog-set-stage-slot! 0 <-> 1`,
;; including bijective PLE `(tbuf0 . tbuf1)` slots) whenever `tot > 64` and unhooked,
;; overlapping chunk `k+1` host staging + tape patching behind chunk `k` GPU execution
;; while preserving per-chunk `residency-wave-guard-execute!` admission, unconditional
;; `dynamic-wind` drain, ticket release, and `stage-slot := 0` restoration.
;; Returns `#(ok? next-tok chunks-run)`.
(def (device-reconcile-canonical-span! prog tenc (toks-s32 : :s32vector) (n-toks : :fixnum)
                                       fg-opt track-id
                                       (run-final-lmhead? : :boolean := #t))
  => :vector
  (let ((tot (fxmin (fxmax 0 n-toks) (s32vector-length toks-s32))))
    (if (fx<= tot 0)
      (vector #t -1 0)
      (let* ((async? (and (fx> tot 64)
                          (not (graph-tape-has-range-submit-hook? tenc))
                          (or (not (gpu-prog-has-ple? prog))
                              (pair? (gpu-prog-ple-slot-pair prog))))))
        (if (not async?)
          (let ((chunk-buf (make-s32vector (fxmin 64 tot) 0)))
            (let lp ((off 0) (chunks 0) (last-tok -1))
              (if (fx>= off tot)
                (vector #t last-tok chunks)
                (let* ((rem   (fx- tot off))
                       (cn    (fxmin 64 rem))
                       (last? (fx= (fx+ off cn) tot))
                       (lm    (if (and last? run-final-lmhead?) 1 0)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i cn))
                    (s32vector-set! chunk-buf i (s32vector-ref toks-s32 (fx+ off i))))
                  (let ((rc (residency-wave-guard-execute!
                              (lambda () (%device-sync-span-chunk! prog tenc chunk-buf cn lm))
                              (lambda (_deny) -99)
                              fg-opt track-id)))
                    (if (fx< (:- rc :fixnum) 0)
                      (vector #f -1 chunks)
                      (lp (fx+ off cn)
                          (fx+ chunks 1)
                          (if (fx= lm 1) (:- rc :fixnum) last-tok))))))))
          (let ((nops      (gpu-prog-op-count prog))
                (cbuf0     (make-s32vector 64 0))
                (cbuf1     (make-s32vector 64 0))
                (st4       (make-u32vector 4 0))
                (in-flight -1)
                (unrel-tks 0))
            (gpu-prog-ensure-batch-capacity! prog 64)
            (dynamic-wind
              void
              (lambda ()
                (let lp ((off 0) (chunks 0) (slot 0) (last-tok -1))
                  (if (fx>= off tot)
                    (vector #t last-tok chunks)
                    (let* ((wm-drain-rc
                            (if (wavefront-watermark-quiesce-needed?/fast QuiescentWatermarkWavePolicy. unrel-tks)
                              (let* ((prev-wm in-flight)
                                     (_clr    (set! in-flight -1))
                                     (rc-wm   (if (fx>= prev-wm 0) (gpu-prog-wait-ticket! prog prev-wm) 0)))
                                (when (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0)
                                  (gpu-prog-release-tickets! prog)
                                  (set! unrel-tks 0))
                                (set! slot 0)
                                rc-wm)
                              0)))
                      (if (not (fx= wm-drain-rc 0))
                        (vector #f -1 chunks)
                        (let* ((rem   (fx- tot off))
                               (cn    (fxmin 64 rem))
                               (last? (fx= (fx+ off cn) tot))
                               (lm    (if (and last? run-final-lmhead?) 1 0))
                               (base  (if (fx= slot 0) cbuf0 cbuf1))
                               (vec   (if (fx= cn 64) base (make-s32vector cn 0)))
                               (p0    (gpu-prog-pos prog))
                               (outn  (if (fx= lm 1) (make-s32vector cn -1) #f)))
                          (do ((i 0 (fx+ i 1))) ((fx>= i cn))
                            (s32vector-set! vec i (s32vector-ref toks-s32 (fx+ off i))))
                          (let ((tk (residency-wave-guard-execute!
                                      (lambda ()
                                        (gpu-prog-set-stage-slot! prog slot)
                                        (let ((rc0 (gpu-prog-begin-wave! prog vec cn 0 #f)))
                                          (if (fx= rc0 0)
                                            (graph-tape-submit-range! tenc 0 nops cn p0 lm 0)
                                            -1)))
                                      (lambda (_deny) -99)
                                      fg-opt track-id)))
                            (if (fx< (:- tk :fixnum) 0)
                              (vector #f -1 chunks)
                              (let ((prev-tk in-flight))
                                (set! in-flight (:- tk :fixnum))
                                (set! unrel-tks (fx+ unrel-tks 1))
                                (let ((rc-prev (if (fx>= prev-tk 0)
                                                 (gpu-prog-wait-ticket! prog prev-tk)
                                                 0)))
                                  (if (not (fx= rc-prev 0))
                                    (vector #f -1 chunks)
                                    (if last?
                                      ;; Final chunk: drain `tk` before `end-wave!` so `outn` & `st4` are ready.
                                      (let* ((tk-last in-flight)
                                             (_clr    (set! in-flight -1))
                                             (rc-last (gpu-prog-wait-ticket! prog tk-last))
                                             (rc-end  (if (fx= rc-last 0)
                                                        (gpu-prog-end-wave! prog cn lm 1 outn st4)
                                                        -1)))
                                        (if (and (fx= rc-end 0) (fx= (u32vector-ref st4 0) 0))
                                          (vector #t (if (fx= lm 1) (s32vector-ref outn (fx- cn 1)) last-tok)
                                                  (fx+ chunks 1))
                                          (vector #f -1 chunks)))
                                      ;; Non-final chunk (`lm = 0`): advance `pos` while `tk` runs on GPU!
                                      (let ((rc-end (gpu-prog-end-wave! prog cn 0 1 #f st4)))
                                        (if (not (fx= rc-end 0))
                                          (vector #f -1 chunks)
                                          (lp (fx+ off cn) (fx+ chunks 1) (fx- 1 slot) last-tok)))))))))))))))
              (lambda ()
                (let ((rem-tk in-flight))
                  (set! in-flight -1)
                  (when (fx>= rem-tk 0)
                    (gpu-prog-wait-ticket! prog rem-tk))
                  (gpu-prog-release-tickets! prog)
                  (gpu-prog-set-stage-slot! prog 0))))))))))

;; ============================================================================
;; 2. Portable Single-Wave Coalesced Parallel M-Cone Execution
;; ============================================================================

(def (device-exec-parallel-mcone-wave! prog tenc (seed-tok : :fixnum)
                                       (wave-bytes : :integer) fg-opt track-id
                                       hole-state (hole-ids : :s32vector) (batch-n : :fixnum))
  => :vector
  (let* ((bn       (fxmax 0 batch-n))
         (budget   (residency-wave-guard-snapshot-budget bn #f #f fg-opt track-id))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (hw-cap   (if has-rec? +mcone-gdn-zero-blit-cap+ +mcone-pure-attn-cap+))
         (cap-h    (fxmin bn (fxmin hw-cap (residency-wave-budget-max-holes budget))))
         (empty    (lambda () (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))))
    (if (or (fx<= bn 0) (not (residency-wave-budget-admit-gpu-wave? budget)) (fx<= cap-h 0))
      (empty)
      (let* ((mseq    (gpu-prog-max-seq prog))
             (P       (gpu-prog-pos prog))
             (nops    (gpu-prog-op-count prog))
             (out-vec (make-vector bn (vector 0 -1 0 #f 1000 200 100)))
             (emmu    (make-emmu-kv-tree mseq))
             (st4     (make-u32vector 4 0)))
        (if (not has-rec?)
          ;; Path A: Pure-Attention Single-Wave Continuous Batching (`is_tree = 2`)
          (let ((S (fxquotient (fxmax 0 (fx- mseq P)) cap-h)))
            (if (fx< S 1)
              (empty)
              (let ((toks   (make-s32vector cap-h seed-tok))
                    (outs   (make-s32vector cap-h -1))
                    (depths (make-u32vector cap-h 0)))
                (do ((i 0 (fx+ i 1))) ((fx>= i cap-h))
                  (let* ((hid (s32vector-ref hole-ids i))
                         (cur (hash-get hole-state hid)))
                    (if (pair? cur)
                      (begin
                        (s32vector-set! toks i (:- (car cur) :fixnum))
                        (u32vector-set! depths i (fxmin (fx- S 1) (:- (cdr cur) :fixnum))))
                      (begin
                        (s32vector-set! toks i seed-tok)
                        (u32vector-set! depths i 0)))))
                (let* ((plan-u8 (stage-continuous-batch-plan! emmu cap-h P S mseq depths))
                       (ok?     (residency-wave-guard-execute!
                                  (lambda ()
                                    (let* ((r0 (gpu-prog-begin-wave! prog toks cap-h 0 plan-u8))
                                           (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cap-h P 1 0) -1))
                                           (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                                           (_rl (gpu-prog-release-tickets! prog))
                                           (r2 (if (= r1 0) (gpu-prog-end-wave! prog cap-h 1 0 outs st4) -1)))
                                      (and (= r2 0) (= (u32vector-ref st4 0) 0))))
                                  (lambda (_d) #f)
                                  fg-opt track-id)))
                  (if (not ok?)
                    (empty)
                    (begin
                      (do ((i 0 (fx+ i 1))) ((fx>= i cap-h))
                        (let ((hid (s32vector-ref hole-ids i))
                              (nt  (s32vector-ref outs i))
                              (d0  (u32vector-ref depths i)))
                          (hash-put! hole-state hid (cons nt (fx+ d0 1)))
                          (vector-set! out-vec i (vector 0 nt 120 #f 1000 200 100))))
                      (vector out-vec wave-bytes)))))))
          ;; Path B: Hybrid Recurrent Read-Only Star-Branch Tree Wave (`is_tree = 1`, zero blits)
          (let ((waves-ran 0))
            (let chunk-lp ((h0 0))
              (when (fx< h0 cap-h)
                (let ((toks  (make-s32vector 8 0))
                      (outs  (make-s32vector 8 -1))
                      (amask (emmu-kv-tree-state-ancestor-masks emmu))
                      (deps  (emmu-kv-tree-state-depths emmu))
                      (tips  (make-s32vector 8 -1))
                      (hidx  (make-s32vector 8 -1))
                      (n-nds 0)
                      (n-hls 0))
                  (let pack ((i h0))
                    (when (and (fx< i cap-h) (fx< n-nds 8))
                      (let* ((hid  (s32vector-ref hole-ids i))
                             (hist (let ((v (hash-get hole-state hid)))
                                     (if (pair? v) v (list seed-tok))))
                             (hlen (length hist))
                             (use  (if (fx> hlen 8) (list-tail hist (fx- hlen 8)) hist))
                             (ulen (length use)))
                        (when (or (fx= n-hls 0) (fx<= (fx+ n-nds ulen) 8))
                          (let ((m 0))
                            (let add ((xs use) (d 0))
                              (when (and (pair? xs) (fx< n-nds 8))
                                (let ((nd n-nds))
                                  (set! m (bitwise-ior m (arithmetic-shift 1 nd)))
                                  (s32vector-set! toks nd (:- (car xs) :fixnum))
                                  (u64vector-set! amask nd m)
                                  (u32vector-set! deps nd d)
                                  (set! n-nds (fx+ n-nds 1))
                                  (add (cdr xs) (fx+ d 1)))))
                            (s32vector-set! tips n-hls (fx- n-nds 1))
                            (s32vector-set! hidx n-hls i)
                            (set! n-hls (fx+ n-hls 1)))
                          (pack (fx+ i 1))))))
                  (when (and (fx> n-nds 0) (fx> n-hls 0))
                    (set! (emmu-kv-tree-state-eff-n emmu) n-nds)
                    (set! (emmu-kv-tree-state-is-chain? emmu) #f)
                    (let* ((plan-u8 (emmu-kv-pack-plan-u8! emmu P 0))
                           (ok?     (residency-wave-guard-execute!
                                      (lambda ()
                                        (let* ((r0 (gpu-prog-begin-wave! prog toks n-nds 0 plan-u8))
                                               (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops n-nds P 1 0) -1))
                                               (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                                               (_rl (gpu-prog-release-tickets! prog))
                                               (r2 (if (= r1 0) (gpu-prog-end-wave! prog n-nds 1 0 outs st4) -1)))
                                          (and (= r2 0) (= (u32vector-ref st4 0) 0))))
                                      (lambda (_d) #f)
                                      fg-opt track-id)))
                      (when ok?
                        (set! waves-ran (fx+ waves-ran 1))
                        (do ((k 0 (fx+ k 1))) ((fx>= k n-hls))
                          (let* ((hi  (s32vector-ref hidx k))
                                 (hid (s32vector-ref hole-ids hi))
                                 (tip (s32vector-ref tips k))
                                 (nt  (s32vector-ref outs tip))
                                 (old (let ((v (hash-get hole-state hid)))
                                        (if (pair? v) v (list seed-tok)))))
                            (hash-put! hole-state hid (append old (list nt)))
                            (vector-set! out-vec hi (vector 0 nt 120 #f 1000 200 100)))))))
                  (chunk-lp (fx+ h0 (fxmax 1 n-hls))))))
            (vector out-vec (* waves-ran wave-bytes))))))))

;; ============================================================================
;; 3. Blind-Device `StratumWaveActuatorIface` Adapter
;; ============================================================================

(defstruct device-stratum-actuator
  ((prog       : :t)
   (tenc       : :t)
   (backend    : decode-backend)
   (wave-bytes : :integer)
   (fg-opt     : :t)
   (track-id   : :fixnum))
  final: #t)

(implement StratumWaveActuatorIface device-stratum-actuator
  (has-recurrent-state?
    (lambda (self)
      (:- (and (gpu-prog-has-recurrent? (device-stratum-actuator-prog self)) #t) :boolean)))
  (max-parallel-holes
    (lambda (self)
      (:- (if (and (gpu-prog-has-recurrent? (device-stratum-actuator-prog self)) #t)
            +mcone-gdn-zero-blit-cap+
            +mcone-pure-attn-cap+)
          :fixnum)))
  (exec-sequential-step!
    (lambda (self in-tok step-seed)
      (let* ((bk      (device-stratum-actuator-backend self))
             (step-fn (decode-backend-step-fn bk)))
        (residency-wave-guard-execute!
          (lambda ()
            (let-values (((nt nanf) (step-fn in-tok 0.0 step-seed)))
              (cons nt nanf)))
          (lambda (_deny) (cons -1 1))
          (device-stratum-actuator-fg-opt self)
          (device-stratum-actuator-track-id self)))))
  (exec-parallel-wave!
    (lambda (self seed-tok hole-state hole-ids batch-n)
      (device-exec-parallel-mcone-wave!
        (device-stratum-actuator-prog self)
        (device-stratum-actuator-tenc self)
        seed-tok
        (device-stratum-actuator-wave-bytes self)
        (device-stratum-actuator-fg-opt self)
        (device-stratum-actuator-track-id self)
        hole-state hole-ids batch-n)))
  (reconcile-canonical-span!
    (lambda (self toks-s32 n-toks run-final-lmhead?)
      (device-reconcile-canonical-span!
        (device-stratum-actuator-prog self)
        (device-stratum-actuator-tenc self)
        toks-s32 n-toks
        (device-stratum-actuator-fg-opt self)
        (device-stratum-actuator-track-id self)
        run-final-lmhead?))))

(def (make-device-stratum-actuator-iface prog (backend : decode-backend)
                                         (tenc-opt #f)
                                         (wave-bytes : :integer := 1000000)
                                         (fg-opt #f)
                                         (track-id : :fixnum := 0))
  (let ((tenc (or tenc-opt (device-stratum-tape-encoder prog))))
    (StratumWaveActuatorIface
      (make-device-stratum-actuator prog tenc backend wave-bytes fg-opt track-id))))
