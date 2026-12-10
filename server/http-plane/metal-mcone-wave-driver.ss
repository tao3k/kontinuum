;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/metal-mcone-wave-driver
;;; Feature:   Zero-Legacy Tree-First Speculative Verification (`mg-exec-tree-wave!`)
;;;            and True Single-Wave Coalesced Space-Like M-Cone Execution
;;;            (`mg-exec-single-wave-mcone!`) on Apple Silicon Metal:
;;;              - Pure-attention models (`Gemma-4`): ONE `is_tree = 2` (`cb_mode`)
;;;                Continuous-Batching GPU wave across all `cap-h` disjoint holes;
;;;              - GDN hybrid models (`openjev-4b`): ONE `is_tree = 1` Zero-Blit
;;;                Read-Only Tree-WY GDN wave (`S_all` & `conv_state` untouched,
;;;                0 snapshot/restore blits, disjoint per-hole ancestor chains!).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`, ZERO raw mutex.

(import :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/epistemic-wave-governor
        :tao3k/kontinuum/runtime/decode/cegar-early-exit-driver
        (only-in :tao3k/kontinuum/runtime/decode/geometric-wave-horizon
                 match-depth->confidence-bp)
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/metal-wave-actuator
        :tao3k/kontinuum/runtime/decode/concurrent-batch-server
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        "metal-span-wave-actuator.ss")

(export
  mg-exec-tree-wave!
  mg-exec-single-wave-mcone!)

(def (%tree-is-linear-chain? (pars : :s32vector) (n : :fixnum)) => :boolean
  (let lp ((i 1 :- :fixnum))
    (cond
      ((fx>= i n) #t)
      ((fx= (s32vector-ref pars i) (fx- i 1)) (lp (fx+ i 1)))
      (else #f))))

;; ============================================================================
;; 1. Tree-First Speculative Metal Wave (`TreeWaveActuatorIface` backend)
;; ============================================================================
;; Verifies a topological speculative tree (`pars[0] = -1`, `0 <= pars[i] < i`)
;; in ONE coalesced Metal wave via `decode-backend-verify-tree-fn` (Zero-Blit
;; Read-Only Tree-WY GDN on `openjev-4b` up to 8 nodes, full `EmmuKvBranchingTree.`
;; up to 64 nodes on pure-attention `Gemma-4`, and Pareto-aligned wide linear chains
;; up to `B=32`!). Returns `#(acc-draft bonus-tok ecb depth-exited? wave-bytes acc-s32)`.
(def (mg-exec-tree-wave! prog tenc backend eos-ids wave-bytes fg-opt track-id
                         pending-tok step-seed toks-in toks-out
                         live-kv-rev live-kv-len
                         sync-s32 sync-n tree-toks tree-pars n-nodes
                         set-state-fn! (wave-gov-opt #f)
                         (mcde-ok? #f) (cegar-opt #f) (draft-conf-bp : :fixnum := -1))
  (let* ((sn     (fxmax 0 (:- sync-n :fixnum)))
         (nn-raw (fxmax 1 (:- n-nodes :fixnum)))
         (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 (fx- nn-raw 1)) #f fg-opt track-id)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin
        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
        (vector 0 -1 0 #f 0 #f))
      ;; Step 1: Optional R1 DFA-forced span lazy KV/GDN sync (`run_lmhead = 0`, 0 LM-Head DRAM!)
      (let* ((cur-pend pending-tok)
             (cur-rev  live-kv-rev)
             (cur-len  live-kv-len)
             (has-ceg? (and (cegar-live-session? cegar-opt) (cegar-live-session-supported? cegar-opt)))
             (sync-ok?
              (if (fx<= sn 0)
                #t
                (let ((rc (residency-wave-guard-execute!
                            (lambda ()
                              (when has-ceg? (cegar-live-flush-tail! cegar-opt))
                              (s32vector-set! toks-in 0 cur-pend)
                              (let cp ((i 0 :- :fixnum))
                                (when (fx< i (fx- sn 1))
                                  (s32vector-set! toks-in (fx+ i 1)
                                                  (s32vector-ref (:- sync-s32 :s32vector) i))
                                  (cp (fx+ i 1))))
                              (gpu-prog-sync-forced-span! prog tenc toks-in sn 0))
                            (lambda (_deny)
                              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                              -99)
                            fg-opt track-id)))
                  (if (fx>= (:- rc :fixnum) 0)
                    (begin
                      (let rec ((i 0 :- :fixnum))
                        (when (fx< i sn)
                          (set! cur-rev (cons (s32vector-ref toks-in i) cur-rev))
                          (rec (fx+ i 1))))
                      (set! cur-len (fx+ cur-len sn))
                      (set! cur-pend (s32vector-ref (:- sync-s32 :s32vector) (fx- sn 1)))
                      (set-state-fn! cur-pend cur-rev cur-len step-seed)
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 5 sn)
                      #t)
                    #f)))))
        (if (not sync-ok?)
          (begin
            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
            (vector 0 -1 0 #f 0 #f))
          (let* ((bk       (:- backend decode-backend))
                 (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
                 (has-ple? (and (gpu-prog-has-ple? prog) #t))
                 (cur-p    (:- ((decode-backend-pos-fn bk)) :fixnum))
                 (max-s    (:- ((decode-backend-max-seq-fn bk)) :fixnum))
                 (seq-rem  (fxmax 0 (fx- max-s 1 cur-p)))
                 (max-g    (residency-wave-budget-max-gamma budget))
                 (raw-n    (fxmin nn-raw (fxmin (fx+ 1 max-g) (fxmin 32 (fx+ 1 seq-rem)))))
                 (linear?  (or (fx<= raw-n 1) (%tree-is-linear-chain? (:- tree-pars :s32vector) raw-n)))
                 (gov-ok?  (epistemic-wave-governor? wave-gov-opt))
                 (cap-ep   (if gov-ok? (epistemic-wave-governor-epoch wave-gov-opt) 0))
                 (conf-bp  (if (fx>= draft-conf-bp 0)
                             draft-conf-bp
                             (if linear?
                               (cond
                                 ((fx>= raw-n 17) (match-depth->confidence-bp 6 #f))
                                 ((fx>= raw-n 9)  (match-depth->confidence-bp 4 #f))
                                 ((fx>= raw-n 5)  (match-depth->confidence-bp 3 #f))
                                 (else            (match-depth->confidence-bp 2 #f)))
                               (match-depth->confidence-bp (if (fx>= raw-n 6) 3 2) #t))))
                 (eff-n    (cond
                             ((fx<= seq-rem 0) 0)
                             ((fx<= raw-n 1)   1)
                             ((and (not linear?) has-rec? (not has-ple?))
                              (let ((tcap (fxmin raw-n 8)))
                                (if gov-ok?
                                  (let-values (((chosen-b ep)
                                                (epistemic-wave-governor-select-batch!
                                                  wave-gov-opt (fx- tcap 1) max-g seq-rem 8 conf-bp)))
                                    (set! cap-ep ep)
                                    chosen-b)
                                  tcap)))
                             ((and linear? gov-ok?)
                              (let-values (((chosen-b ep)
                                            (epistemic-wave-governor-select-batch!
                                              wave-gov-opt (fx- raw-n 1) max-g seq-rem 32 conf-bp)))
                                (set! cap-ep ep)
                                chosen-b))
                             (linear?
                              ;; Apple Silicon Pareto tile alignment avoiding [9..11] & [17..27] anti-cliffs
                              (let ((dn (fx- raw-n 1)))
                                (fx+ 1 (cond ((and (fx>= dn 8) (fx<= dn 10)) 7)
                                             ((and (fx>= dn 16) (fx<= dn 26)) 15)
                                             (else dn)))))
                             (else raw-n)))
                 (tw0      (time->seconds (current-time)))
                 (next-sd  (fx+ step-seed 1)))
            (cond
              ((fx<= eff-n 0)
               (vector 0 (car eos-ids) 0 #f 0 #f))
              ((fx= eff-n 1)
               (let* ((use-ceg? (and mcde-ok? has-ceg?))
                      (res (residency-wave-guard-execute!
                             (lambda ()
                               (if use-ceg?
                                 (let-values (((nt nanf dex? _marg)
                                               (cegar-live-exec-step! cegar-opt cur-pend #t)))
                                   (vector nt nanf dex?))
                                 (begin
                                   (when has-ceg? (cegar-live-flush-tail! cegar-opt))
                                   (let-values (((nt nanf) ((decode-backend-step-fn bk) cur-pend 0.0 step-seed)))
                                     (vector nt nanf #f)))))
                             (lambda (_deny)
                               (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                               (vector -1 1 #f))
                             fg-opt track-id)))
                 (let ((nt (:- (vector-ref res 0) :fixnum))
                       (nanf (:- (vector-ref res 1) :fixnum))
                       (dex? (and (vector-ref res 2) #t)))
                   (if (or (fx< nt 0) (not (fx= nanf 0)))
                     (begin
                       (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                       (vector 0 -1 0 #f 0 #f))
                     (begin
                       (when gov-ok?
                         (let ((wus (inexact->exact (round (* (- (time->seconds (current-time)) tw0) 1000000.0)))))
                           (epistemic-wave-governor-observe-wave! wave-gov-opt cap-ep 1 0 wus)))
                       (set-state-fn! nt (cons cur-pend cur-rev) (fx+ cur-len 1) next-sd)
                       (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                       (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 1)
                       (vector 0 nt (if dex? 50 220) dex? wave-bytes #f))))))
              (else
               (let ((pars-in (make-s32vector eff-n -1))
                     (tv      (:- tree-toks :s32vector))
                     (pv      (:- tree-pars :s32vector)))
                 (s32vector-set! toks-in 0 cur-pend)
                 (s32vector-set! pars-in 0 -1)
                 (do ((i 1 (fx+ i 1))) ((fx>= i eff-n))
                   (s32vector-set! toks-in i (s32vector-ref tv i))
                   (s32vector-set! pars-in i (s32vector-ref pv i)))
                 (let* ((eff-lin? (or linear? (%tree-is-linear-chain? pars-in eff-n)))
                        (res (residency-wave-guard-execute!
                               (lambda ()
                                 (when has-ceg? (cegar-live-flush-tail! cegar-opt))
                                 (let-values (((na nanf)
                                               (if eff-lin?
                                                 ((decode-backend-verify-batch-fn bk)
                                                  toks-in eff-n 0.0 step-seed toks-out)
                                                 ((decode-backend-verify-tree-fn bk)
                                                  toks-in pars-in #f eff-n 0 0.0 step-seed toks-out))))
                                   (cons na nanf)))
                               (lambda (_deny)
                                 (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                 (cons 0 1))
                               fg-opt track-id)))
                   (let ((na (:- (car res) :fixnum)) (nanf (:- (cdr res) :fixnum)))
                     (if (or (fx<= na 0) (not (fx= nanf 0)))
                       (begin
                         (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                         (vector 0 -1 0 #f 0 #f))
                       (let* ((acc-draft (fxmax 0 (fxmin (fx- eff-n 1) (fx- na 1))))
                              (bonus-tok (s32vector-ref toks-out acc-draft))
                              (acc-vec   (if (fx> acc-draft 0) (make-s32vector acc-draft 0) #f)))
                         (when gov-ok?
                           (let ((wus (inexact->exact (round (* (- (time->seconds (current-time)) tw0) 1000000.0)))))
                             (epistemic-wave-governor-observe-wave! wave-gov-opt cap-ep eff-n acc-draft wus)))
                         ;; Exact winning-path KV history commit: `[cur-pend, toks-out[0], ..., toks-out[acc-draft-1]]`!
                         (set! cur-rev (cons cur-pend cur-rev))
                         (do ((i 0 (fx+ i 1))) ((fx>= i acc-draft))
                           (let ((tk (s32vector-ref toks-out i)))
                             (s32vector-set! acc-vec i tk)
                             (set! cur-rev (cons tk cur-rev))))
                         (set-state-fn! bonus-tok cur-rev (fx+ cur-len na) next-sd)
                         (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                         (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 na)
                         (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 3 (fx- eff-n 1))
                         (when (fx> acc-draft 0)
                           (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 4 acc-draft))
                         (vector acc-draft bonus-tok (if (fx> acc-draft 0) 60 220) #f wave-bytes acc-vec))))))))))))))

;; ============================================================================
;; 2. True Single-Wave Coalesced Space-Like M-Cone (`BatchedWaveActuatorIface`)
;; ============================================================================
;; Executes ALL `cap-h` parked space-like holes in ONE SINGLE Metal GPU wave:
;;   - Pure-attention (`has-rec? = #f`): `is_tree = 2` (`cb_mode` Continuous Batching)
;;   - Recurrent GDN  (`has-rec? = #t`): `is_tree = 1` Star-Branch Tree-WY GDN
;;     (disjoint per-hole ancestor chains, read-only `S_all` & `conv_state`, ZERO blits!).
(def (mg-exec-single-wave-mcone! prog tenc pending-tok wave-bytes fg-opt track-id
                                 hole-state hole-ids batch-n)
  (let* ((bn     (fxmax 0 (:- batch-n :fixnum)))
         (budget (residency-wave-guard-snapshot-budget bn #f #f fg-opt track-id))
         (cap-h  (fxmin bn (residency-wave-budget-max-holes budget)))
         (empty  (lambda () (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))))
    (if (or (fx<= bn 0) (not (residency-wave-budget-admit-gpu-wave? budget)) (fx<= cap-h 0))
      (begin
        (when (fx> bn 0)
          (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1))
        (empty))
      (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
             (mseq     (gpu-prog-max-seq prog))
             (P        (gpu-prog-pos prog))
             (nops     (gpu-prog-op-count prog))
             (hids     (:- hole-ids :s32vector))
             (out-vec  (make-vector bn (vector 0 -1 0 #f 1000 200 100)))
             (emmu     (make-emmu-kv-tree mseq))
             (st4      (make-u32vector 4 0)))
        (if (not has-rec?)
          ;; Path A: Pure-Attention Single-Wave Continuous Batching (`is_tree = 2`, `cb_mode`)!
          (let ((S (fxquotient (fxmax 0 (fx- mseq P)) cap-h)))
            (if (fx< S 1)
              (empty)
              (let ((toks   (make-s32vector cap-h pending-tok))
                    (outs   (make-s32vector cap-h -1))
                    (depths (make-u32vector cap-h 0)))
                (do ((i 0 (fx+ i 1))) ((fx>= i cap-h))
                  (let* ((hid (s32vector-ref hids i))
                         (cur (hash-get hole-state hid)))
                    (if (pair? cur)
                      (begin
                        (s32vector-set! toks i (:- (car cur) :fixnum))
                        (u32vector-set! depths i (fxmin (fx- S 1) (:- (cdr cur) :fixnum))))
                      (begin
                        (s32vector-set! toks i pending-tok)
                        (u32vector-set! depths i 0)))))
                (let* ((plan-u8 (stage-continuous-batch-plan! emmu cap-h P S mseq depths))
                       (ok?     (residency-wave-guard-execute!
                                  (lambda ()
                                    (let* ((r0 (gpu-prog-begin-wave! prog toks cap-h 0 plan-u8))
                                           (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cap-h P 1 0) -1))
                                           (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                                           (r2 (if (= r1 0) (gpu-prog-end-wave! prog cap-h 1 0 outs st4) -1)))
                                      (and (= r2 0) (= (u32vector-ref st4 0) 0))))
                                  (lambda (_d)
                                    (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                    #f)
                                  fg-opt track-id)))
                  (if (not ok?)
                    (begin
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                      (empty))
                    (begin
                      (do ((i 0 (fx+ i 1))) ((fx>= i cap-h))
                        (let ((hid (s32vector-ref hids i))
                              (nt  (s32vector-ref outs i))
                              (d0  (u32vector-ref depths i)))
                          (hash-put! hole-state hid (cons nt (fx+ d0 1)))
                          (vector-set! out-vec i (vector 0 nt 120 #f 1000 200 100))))
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 cap-h)
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 6 cap-h)
                      (vector out-vec wave-bytes)))))))
          ;; Path B: Recurrent GDN Single-Wave Star-Branch Tree-WY GDN (`is_tree = 1`, ZERO blits!)
          ;; Packs independent hole ancestor chains into `<= 8`-node read-only waves (`adv = 0`).
          (let ((waves-ran 0) (holes-ok 0))
            (let chunk-lp ((h0 0 :- :fixnum))
              (when (fx< h0 cap-h)
                ;; Pack as many holes as fit in `<= 8` total nodes (all 3 holes fit in 1 wave for steps 1-2!)
                (let ((toks  (make-s32vector 8 0))
                      (outs  (make-s32vector 8 -1))
                      (amask (emmu-kv-tree-state-ancestor-masks emmu))
                      (deps  (emmu-kv-tree-state-depths emmu))
                      (tips  (make-s32vector 8 -1))
                      (hidx  (make-s32vector 8 -1))
                      (n-nds 0)
                      (n-hls 0))
                  (let pack ((i h0 :- :fixnum))
                    (when (and (fx< i cap-h) (fx< n-nds 8))
                      (let* ((hid  (s32vector-ref hids i))
                             (hist (let ((v (hash-get hole-state hid)))
                                     (if (pair? v) v (list pending-tok))))
                             (hlen (length hist))
                             ;; Keep at most 8-step local suffix per hole when exceeding 8
                             (use  (if (fx> hlen 8) (list-tail hist (fx- hlen 8)) hist))
                             (ulen (length use)))
                        (when (or (fx= n-hls 0) (fx<= (fx+ n-nds ulen) 8))
                          (let ((start-nd n-nds) (m 0))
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
                           ;; `is_tree = 1`, `save-rec = 0`, `adv = 0` -> Tree-WY GDN read-only (`S_all` untouched!)
                           (ok?     (residency-wave-guard-execute!
                                      (lambda ()
                                        (let* ((r0 (gpu-prog-begin-wave! prog toks n-nds 0 plan-u8))
                                               (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops n-nds P 1 0) -1))
                                               (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                                               (r2 (if (= r1 0) (gpu-prog-end-wave! prog n-nds 1 0 outs st4) -1)))
                                          (and (= r2 0) (= (u32vector-ref st4 0) 0))))
                                      (lambda (_d)
                                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                        #f)
                                      fg-opt track-id)))
                      (when ok?
                        (set! waves-ran (fx+ waves-ran 1))
                        (do ((k 0 (fx+ k 1))) ((fx>= k n-hls))
                          (let* ((hi  (s32vector-ref hidx k))
                                 (hid (s32vector-ref hids hi))
                                 (tip (s32vector-ref tips k))
                                 (nt  (s32vector-ref outs tip))
                                 (old (let ((v (hash-get hole-state hid)))
                                        (if (pair? v) v (list pending-tok)))))
                            (hash-put! hole-state hid (append old (list nt)))
                            (vector-set! out-vec hi (vector 0 nt 120 #f 1000 200 100))
                            (set! holes-ok (fx+ holes-ok 1)))))))
                  (chunk-lp (fx+ h0 (fxmax 1 n-hls))))))
            (when (fx> waves-ran 0)
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 waves-ran)
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 holes-ok)
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 6 cap-h))
            (vector out-vec (* waves-ran wave-bytes))))))))
