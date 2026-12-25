;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 × Law 7 × Law 8 Zero-Extra-Weight-DRAM In-Silicon Live Logit Entropy
;;; Sensor Driver (`runtime/wavefront/logit-entropy-sensor.ss`).
;;;
;;; Formal Proofs:
;;;   - `LiveEntropyFeedbackAndValuePerByteCoRoutingSafety.lean` (Theorems LE-0..LE-5 & `[RED-NEG-LE-1..5]`)
;;;   - `IcsLiveEntropyFeedbackCoRoutingSpec.lean` (`LeanPoo.Quint` unbounded `Protocol` + 4 delta mutants).
;;;
;;; Architectural Properties:
;;;   - Model-blind discovery across ANY compiled `gpu-program` (dense OR MoE, Q4_0 / Q6_K / Q8_0):
;;;     locates `+mg-op-lm-head-argmax+` (`op[0] = 20`) and allocates ONLY `528 B (< 1 KiB)` total
;;;     GPU memory (`out_ent[64]` + `out_mrg[64]` + `stats[4]`) across ALL `B = 1..64` (`Theorem LE-5`)!
;;;   - 100% READ-ONLY on `blk_val`, `out_tok`, `out_val` (Law 2 `0-ULP` target distribution sanctity).
;;;   - 100% Dyadic Tape-Cache Compatible: emits `kont_logit_entropy_b` (`gx = B`, `tg = 256`)
;;;     patching `gx` in-place via `tape-patch-record-batch-mul!` (ZERO `ndy!`, ZERO extra compiles!).
;;;   - Fail-Closed Prefill Guard (`Theorem LE-1a`): emits `0` dispatches whenever `last-lm-nb == 0`
;;;     (`run-lm? == #f` during chunked prompt prefill).
;;;   - Monotonic Wave-Nonce Freshness (`Theorem LE-3`): `logit-entropy-sensor-poll-wave!` returns
;;;     `fresh? = #t` iff GPU `stats[0] > last-seen-gpu-waves`, strictly rejecting stale replay when
;;;     op `20` was bypassed (e.g., `ExactBitplaneLmHeadPruner.` or `R1` forced grammar spans).
;;;   - Reuses existing GPU library slot `+gqa-certified-super32-lib-slot+` (slot 2).
;;;   - Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
                 emit-gqa-certified-super32-f16-msl)
        "certified-super32-driver.ss"
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss")

(export
  +logit-entropy-max-batch+
  +logit-entropy-stats-words+
  +logit-entropy-nan-fallback-bits+
  (struct-out logit-entropy-sensor)
  logit-entropy-sensor-discover!
  logit-entropy-sensor-free!
  logit-entropy-sensor-reset-stats!
  logit-entropy-sensor-poll-wave!
  logit-entropy-sensor-poll-accepted!
  logit-entropy-sensor-read-silicon-stats!
  logit-entropy-sensor-install!
  logit-entropy-sensor-restore!
  with-logit-entropy-sensor
  logit-entropy-sensor-stats
  LogitEntropySensor.)

(def +logit-entropy-max-batch+         64)
(def +logit-entropy-stats-words+        4)
(def +logit-entropy-nan-fallback-bits+ 16.0)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(defstruct logit-entropy-sensor
  (prog
   (supported?           : :boolean)
   (lm-op-idx            : :fixnum)
   (blk-val-buf-id       : :fixnum)
   (vocab-size           : :fixnum)
   (p-sensor             : :fixnum)
   (ent-buf-id           : :fixnum)
   (mrg-buf-id           : :fixnum)
   (stats-buf-id         : :fixnum)
   (observer-bytes       : :fixnum)
   (ent-host-f32         : :f32vector)
   (mrg-host-f32         : :f32vector)
   (stats-host-u32       : :u32vector)
   (last-seen-gpu-waves  : :fixnum)
   (last-wave-max-h      : :flonum)
   (last-wave-spine-h    : :flonum)
   (last-wave-min-margin : :flonum)
   (fresh-polls          : :fixnum)
   (stale-skips          : :fixnum)
   (emitted-dispatches   : :fixnum)
   (freed?               : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#logit-entropy-sensor)

(def (%ensure-sensor-pso! prog) => :fixnum
  (let ((existing (:- (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+
                                             "kont_logit_entropy_b" -1 0 0 0 0) :fixnum)))
    (if (fx>= existing 0)
      existing
      (let* ((msl (emit-gqa-certified-super32-f16-msl))
             (rc  (:- (gpu-prog-load-library! prog +gqa-certified-super32-lib-slot+ msl 1) :fixnum)))
        (if (fx< rc 0)
          -1
          (:- (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+
                                     "kont_logit_entropy_b" -1 0 0 0 0) :fixnum))))))

;; Model-blind discovery across ANY compiled `gpu-program` (`528 B` GPU footprint!).
(def (logit-entropy-sensor-discover! prog) => logit-entropy-sensor
  (if (not prog)
    (make-logit-entropy-sensor
      #f #f -1 -1 0 -1 -1 -1 -1 0
      (make-f32vector 0 0.0) (make-f32vector 0 0.0) (make-u32vector 0 0)
      0 0.0 0.0 0.0 0 0 0 #t)
    (let* ((nops (gpu-prog-op-count prog))
           (meta (make-u32vector 40 0))
           (lm-i -1)
           (bv-b -1)
           (voc  0))
      (let lp ((i (fx- nops 1)))
        (when (and (fx>= i 0) (fx< lm-i 0))
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-lm-head-argmax+)
            (begin
              (set! lm-i i)
              (set! bv-b (u32vector-ref meta 3)) ;; b2 = blk_val (`[B x nb]`)
              (set! voc  (u32vector-ref meta 25)))
            (lp (fx- i 1)))))
      (let* ((has-lm? (and (fx>= lm-i 0) (fx>= bv-b 0) (fx> voc 0)))
             (pso     (if has-lm? (%ensure-sensor-pso! prog) -1))
             (ebytes  (fx* +logit-entropy-max-batch+ 4))
             (mbytes  (fx* +logit-entropy-max-batch+ 4))
             (sbytes  (fx* +logit-entropy-stats-words+ 4))
             (ebuf    (if (fx>= pso 0) (gpu-prog-alloc-raw-buf! prog ebytes 0) -1))
             (mbuf    (if (fx>= ebuf 0) (gpu-prog-alloc-raw-buf! prog mbytes 0) -1))
             (sbuf    (if (fx>= mbuf 0) (gpu-prog-alloc-raw-buf! prog sbytes 0) -1))
             (ok?     (and has-lm? (fx>= pso 0) (fx>= ebuf 0) (fx>= mbuf 0) (fx>= sbuf 0))))
        (when (and (not ok?) (fx>= ebuf 0)) (gpu-prog-free-buf! prog ebuf))
        (when (and (not ok?) (fx>= mbuf 0)) (gpu-prog-free-buf! prog mbuf))
        (when (and (not ok?) (fx>= sbuf 0)) (gpu-prog-free-buf! prog sbuf))
        (let* ((ef (make-f32vector (if ok? +logit-entropy-max-batch+ 0) 0.0))
               (mf (make-f32vector (if ok? +logit-entropy-max-batch+ 0) 0.0))
               (su (make-u32vector (if ok? +logit-entropy-stats-words+ 0) 0)))
          (when ok?
            (gpu-prog-write-u32! prog sbuf 0 su +logit-entropy-stats-words+))
          (make-logit-entropy-sensor
            prog ok? (if ok? lm-i -1) (if ok? bv-b -1) voc
            (if ok? pso -1)
            (if ok? ebuf -1) (if ok? mbuf -1) (if ok? sbuf -1)
            (if ok? (fx+ ebytes (fx+ mbytes sbytes)) 0)
            ef mf su 0 0.0 0.0 0.0 0 0 0 (not ok?)))))))

(def (logit-entropy-sensor-free! (sens : logit-entropy-sensor)) => :boolean
  (using (s sens :- logit-entropy-sensor)
    (if s.freed?
      #t
      (begin
        (when (and s.prog (fx>= s.ent-buf-id 0))
          (gpu-prog-free-buf! s.prog s.ent-buf-id))
        (when (and s.prog (fx>= s.mrg-buf-id 0))
          (gpu-prog-free-buf! s.prog s.mrg-buf-id))
        (when (and s.prog (fx>= s.stats-buf-id 0))
          (gpu-prog-free-buf! s.prog s.stats-buf-id))
        (set! s.ent-buf-id -1)
        (set! s.mrg-buf-id -1)
        (set! s.stats-buf-id -1)
        (set! s.freed? #t)
        #t))))

(def (logit-entropy-sensor-reset-stats! (sens : logit-entropy-sensor)) => :void
  (using (s sens :- logit-entropy-sensor)
    (when (and s.supported? (not s.freed?) (fx>= s.stats-buf-id 0))
      (do ((i 0 (fx+ i 1))) ((fx= i +logit-entropy-stats-words+))
        (u32vector-set! s.stats-host-u32 i 0))
      (gpu-prog-write-u32! s.prog s.stats-buf-id 0 s.stats-host-u32 +logit-entropy-stats-words+)
      (set! s.last-seen-gpu-waves 0)
      (set! s.fresh-polls 0)
      (set! s.stale-skips 0)))
  (void))

;; Read 4 live GPU silicon counters:
;; `(values waves-sensed rows-sensed spike-rows calm-rows)`.
(def (logit-entropy-sensor-read-silicon-stats! (sens : logit-entropy-sensor))
  (using (s sens :- logit-entropy-sensor)
    (if (or (not s.supported?) s.freed? (fx< s.stats-buf-id 0))
      (values 0 0 0 0)
      (begin
        (gpu-prog-read-u32! s.prog s.stats-buf-id 0 s.stats-host-u32 +logit-entropy-stats-words+)
        (values (u32vector-ref s.stats-host-u32 0)
                (u32vector-ref s.stats-host-u32 1)
                (u32vector-ref s.stats-host-u32 2)
                (u32vector-ref s.stats-host-u32 3))))))

;; Poll completed decode wave entropy (`B` active rows, `1 <= B <= 64`) with strict
;; monotonic GPU wave-nonce freshness (`Theorem LE-3`)!
;; Returns `(values fresh? max-h-bits spine-h-bits min-margin)`.
(def (logit-entropy-sensor-poll-wave!
       (sens : logit-entropy-sensor)
       (B : :fixnum := 1))
  (using (s sens :- logit-entropy-sensor)
    (if (or (not s.supported?) s.freed? (fx< s.stats-buf-id 0) (fx<= B 0))
      (values #f 0.0 0.0 0.0)
      (begin
        (gpu-prog-read-u32! s.prog s.stats-buf-id 0 s.stats-host-u32 +logit-entropy-stats-words+)
        (let ((gw (u32vector-ref s.stats-host-u32 0)))
          (if (fx<= gw s.last-seen-gpu-waves)
            (begin
              (set! s.stale-skips (fx+ s.stale-skips 1))
              (values #f s.last-wave-max-h s.last-wave-spine-h s.last-wave-min-margin))
            (let ((n (fxmax 1 (fxmin +logit-entropy-max-batch+ B))))
              (set! s.last-seen-gpu-waves gw)
              (gpu-prog-read-f32! s.prog s.ent-buf-id 0 s.ent-host-f32 n)
              (gpu-prog-read-f32! s.prog s.mrg-buf-id 0 s.mrg-host-f32 n)
              (let ((h0   (f32vector-ref s.ent-host-f32 0))
                    (m0   (f32vector-ref s.mrg-host-f32 0)))
                (let ((sh   (if (and (flfinite? h0) (fl>= h0 0.0)) h0 +logit-entropy-nan-fallback-bits+))
                      (mm0  (if (and (flfinite? m0) (fl>= m0 0.0)) m0 0.0)))
                  (let lp ((b 1) (mx sh) (mn mm0))
                    (if (fx>= b n)
                      (begin
                        (set! s.last-wave-max-h mx)
                        (set! s.last-wave-spine-h sh)
                        (set! s.last-wave-min-margin mn)
                        (set! s.fresh-polls (fx+ s.fresh-polls 1))
                        (values #t mx sh mn))
                      (let* ((hb  (f32vector-ref s.ent-host-f32 b))
                             (mb  (f32vector-ref s.mrg-host-f32 b))
                             (hbf (if (and (flfinite? hb) (fl>= hb 0.0)) hb +logit-entropy-nan-fallback-bits+))
                             (mbf (if (and (flfinite? mb) (fl>= mb 0.0)) mb 0.0)))
                        (lp (fx+ b 1) (flmax mx hbf) (flmin mn mbf))))))))))))))

;; Poll completed speculative tree wave entropy strictly across the accepted node
;; indices `acc-nodes[0 .. n-acc - 1]` (`WideVerifyBk128OccupancyAndAcceptedEntropyLaw.lean`
;; Section 3): eliminates rejected-fork entropy/margin pollution on branched trees while
;; reading only `max(acc-nodes) + 1` floats from UMA (`< 2 us`). Falls back to
;; `logit-entropy-sensor-poll-wave!` when `acc-nodes` is `#f` or not an `s32vector`.
(def (logit-entropy-sensor-poll-accepted!
       (sens : logit-entropy-sensor)
       acc-nodes
       (n-acc : :fixnum := 1))
  (if (or (not (s32vector? acc-nodes)) (fx<= n-acc 0) (fx< (s32vector-length acc-nodes) n-acc))
    (logit-entropy-sensor-poll-wave! sens n-acc)
    (using (s sens :- logit-entropy-sensor)
      (if (or (not s.supported?) s.freed? (fx< s.stats-buf-id 0))
        (values #f 0.0 0.0 0.0)
        (begin
          (gpu-prog-read-u32! s.prog s.stats-buf-id 0 s.stats-host-u32 +logit-entropy-stats-words+)
          (let ((gw (u32vector-ref s.stats-host-u32 0)))
            (if (fx<= gw s.last-seen-gpu-waves)
              (begin
                (set! s.stale-skips (fx+ s.stale-skips 1))
                (values #f s.last-wave-max-h s.last-wave-spine-h s.last-wave-min-margin))
              (let* ((cnt     (fxmin +logit-entropy-max-batch+ n-acc))
                     (max-idx (let mlp ((k 0) (hi 0))
                                (if (fx>= k cnt)
                                  hi
                                  (let ((idx (fxmax 0 (fxmin (fx- +logit-entropy-max-batch+ 1)
                                                             (s32vector-ref acc-nodes k)))))
                                    (mlp (fx+ k 1) (fxmax hi idx))))))
                     (read-n  (fxmin +logit-entropy-max-batch+ (fx+ max-idx 1))))
                (set! s.last-seen-gpu-waves gw)
                (gpu-prog-read-f32! s.prog s.ent-buf-id 0 s.ent-host-f32 read-n)
                (gpu-prog-read-f32! s.prog s.mrg-buf-id 0 s.mrg-host-f32 read-n)
                (let* ((i0  (fxmax 0 (fxmin (fx- read-n 1) (s32vector-ref acc-nodes 0))))
                       (h0  (f32vector-ref s.ent-host-f32 i0))
                       (m0  (f32vector-ref s.mrg-host-f32 i0))
                       (sh  (if (and (flfinite? h0) (fl>= h0 0.0)) h0 +logit-entropy-nan-fallback-bits+))
                       (mm0 (if (and (flfinite? m0) (fl>= m0 0.0)) m0 0.0)))
                  (let lp ((k 1) (mx sh) (mn mm0))
                    (if (fx>= k cnt)
                      (begin
                        (set! s.last-wave-max-h mx)
                        (set! s.last-wave-spine-h sh)
                        (set! s.last-wave-min-margin mn)
                        (set! s.fresh-polls (fx+ s.fresh-polls 1))
                        (values #t mx sh mn))
                      (let* ((ik  (fxmax 0 (fxmin (fx- read-n 1) (s32vector-ref acc-nodes k))))
                             (hb  (f32vector-ref s.ent-host-f32 ik))
                             (mb  (f32vector-ref s.mrg-host-f32 ik))
                             (hbf (if (and (flfinite? hb) (fl>= hb 0.0)) hb +logit-entropy-nan-fallback-bits+))
                             (mbf (if (and (flfinite? mb) (fl>= mb 0.0)) mb 0.0)))
                        (lp (fx+ k 1) (flmax mx hbf) (flmin mn mbf))))))))))))))

;; Install `LogitEntropySensor.` onto `tenc`'s `post-op-hook` plane (chaining cleanly with
;; any prior op-8 hooks). Emits `kont_logit_entropy_b` right after `+mg-op-lm-head-argmax+`
;; (`op[0] = 20`) ONLY when `last-lm-nb > 0` (`run-lm? == #t`, `Theorem LE-1a`), patching
;; `gx = B` in-place via `tape-patch-record-batch-mul!` (`ZERO` `ndy!`, 100% dyadic!).
(def (logit-entropy-sensor-install! (tenc : graph-tape-encoder)
                                    (sens : logit-entropy-sensor))
  (using (s sens :- logit-entropy-sensor)
    (let* ((prev-pair (graph-tape-encoder-post-op-hook tenc))
           (prev-fn   (and prev-pair (cdr prev-pair)))
           (prev-tag  (and prev-pair (car prev-pair)))
           (col       (graph-tape-encoder-patch-col tenc))
           (new-tag   (list 'logit-entropy-sensor s.lm-op-idx prev-tag)))
      (graph-tape-set-post-op-hook!
        tenc new-tag
        (lambda (op-i op B emit-tg! ndy!)
          (when prev-fn (prev-fn op-i op B emit-tg! ndy!))
          (when (and s.supported? (not s.freed?)
                     (fx= op-i s.lm-op-idx)
                     (fx= (u32vector-ref op 0) +mg-op-lm-head-argmax+)
                     (fx>= B 1) (fx<= B +logit-entropy-max-batch+))
            (let ((nb (graph-tape-encoder-last-lm-nb tenc)))
              (when (fx> nb 0)
                (let ((base (emit-tg! s.p-sensor B 1 1 256 1 1
                                      `((0 ,(%h-dev s.blk-val-buf-id))
                                        (1 ,(%h-dev s.ent-buf-id))
                                        (2 ,(%h-dev s.mrg-buf-id))
                                        (3 ,(%h-dev s.stats-buf-id)))
                                      `((4 ,nb ,+logit-entropy-max-batch+ 0 0)))))
                  ;; Dyadic `gx = B` batch-mul patch (`0` tape recompiles across `B = 8 -> 5`!).
                  (when (and (fixnum? base) (fx>= base 0))
                    (tape-patch-record-batch-mul! col (fx+ base 8) 1))
                  (set! s.emitted-dispatches (fx+ s.emitted-dispatches 1))))))))
      (graph-tape-invalidate-tapes! tenc)
      prev-pair)))

(def (logit-entropy-sensor-restore! (tenc : graph-tape-encoder) prev-pair) => :void
  (if prev-pair
    (graph-tape-set-post-op-hook! tenc (car prev-pair) (cdr prev-pair))
    (graph-tape-clear-post-op-hook! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-logit-entropy-sensor (tenc : graph-tape-encoder)
                                (sens : logit-entropy-sensor)
                                thunk)
  (let ((prev (logit-entropy-sensor-install! tenc sens)))
    (try
      (thunk sens)
      (finally
        (logit-entropy-sensor-restore! tenc prev)))))

(def (logit-entropy-sensor-stats (sens : logit-entropy-sensor)) => :list
  (using (s sens :- logit-entropy-sensor)
    (let-values (((gw rw sp cm) (logit-entropy-sensor-read-silicon-stats! sens)))
      `((supported?           . ,s.supported?)
        (lm-op-idx            . ,s.lm-op-idx)
        (vocab-size           . ,s.vocab-size)
        (observer-bytes       . ,s.observer-bytes)
        (gpu-waves-sensed     . ,gw)
        (gpu-rows-sensed      . ,rw)
        (gpu-spike-rows       . ,sp)
        (gpu-calm-rows        . ,cm)
        (last-seen-gpu-waves  . ,s.last-seen-gpu-waves)
        (last-wave-max-h      . ,s.last-wave-max-h)
        (last-wave-spine-h    . ,s.last-wave-spine-h)
        (last-wave-min-margin . ,s.last-wave-min-margin)
        (fresh-polls          . ,s.fresh-polls)
        (stale-skips          . ,s.stale-skips)
        (emitted-dispatches   . ,s.emitted-dispatches)
        (freed?               . ,s.freed?)))))

(.def (LogitEntropySensor. self [AlgorithmEngineBase.])
  feature-name:        'decode-in-silicon-logit-entropy-sensor
  implementation-name: 'zero-extra-weight-dram-dyadic-block-max-shannon-entropy-sensor
  zero-ulp-exact?:     #t
  discover!:           logit-entropy-sensor-discover!
  free!:               logit-entropy-sensor-free!
  reset-stats!:        logit-entropy-sensor-reset-stats!
  poll-wave!:          logit-entropy-sensor-poll-wave!
  poll-accepted!:      logit-entropy-sensor-poll-accepted!
  read-silicon-stats!: logit-entropy-sensor-read-silicon-stats!
  install!:            logit-entropy-sensor-install!
  restore!:            logit-entropy-sensor-restore!
  with-sensor:         with-logit-entropy-sensor
  stats:               logit-entropy-sensor-stats)
