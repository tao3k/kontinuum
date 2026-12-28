;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/whitebox-repulsion-session
;;; Feature:   Live Metal GPU Split-Tape Orthogonal Dead-Basin Repulsion,
;;;            Zero-Token GDN+KV Lineage Rewind & UMA Task-Circuit Compiler Wiring
;;;            (`< 260 LOC`, pure Scheme, zero new C/FFI).

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
        "./session-lineage.ss")

(export
  +max-repulsion-retries-cap+
  +max-mcone-batch-width+
  mtl-graph-inspect-residual-layers
  mtl-graph-find-lmhead-val-buf
  mtl-graph-session-record-dead-basin!
  mtl-graph-session-rewind-with-orthogonal-repulsion!
  mtl-graph-session-bounded-repulsion-escape!
  mtl-graph-session-eval-mcone-batch!
  mtl-graph-session-compile-uma-circuit)

(declare (block) (standard-bindings) (extended-bindings))

(def +max-repulsion-retries-cap+ 4)
(def +max-mcone-batch-width+     16)

;; Model-agnostically inspect any compiled Metal `gpu-program` tape to locate
;; the residual stream buffer `x-buf` and exact `[start-op . end-op)` range
;; for each transformer / hybrid-GDN layer block.
(def (mtl-graph-inspect-residual-layers prog)
  (let* ((nops (gpu-prog-op-count prog))
         (opv  (make-u32vector 40 0)))
    (gpu-prog-read-op prog 0 opv)
    (let ((x-buf    (u32vector-ref opv 1))
          (res-adds '()))
      (do ((i 0 (fx+ i 1))) ((fx>= i nops))
        (gpu-prog-read-op prog i opv)
        (when (and (fx= (u32vector-ref opv 0) +mg-op-residual-add+)
                   (fx= (u32vector-ref opv 1) x-buf))
          (set! res-adds (cons i res-adds))))
      (let* ((ra (reverse res-adds))
             (blocks (let blp ((xs ra) (ps 1) (acc '()))
                       (if (or (null? xs) (null? (cdr xs)))
                         (list->vector (reverse acc))
                         (let ((eo (fx+ (cadr xs) 1)))
                           (blp (cddr xs) eo (cons (cons ps eo) acc)))))))
        (values x-buf blocks nops)))))

;; Record `n-steps` (>= 2) of a refuted reasoning branch on live Metal GPU,
;; capturing residual states at `steer-layer` directly from UMA `x-buf` and
;; returning `(values raw-delta-norm unit-v-bad recorded-toks)`.
(def (mtl-graph-session-record-dead-basin! sess (steer-layer : :fixnum) (n-steps : :fixnum := 6))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-record-dead-basin!: invalid session vector" sess))
  (let* ((g    (vector-ref sess 2))
         (tenc (vector-ref sess 14))
         (hdim (let ((opv (make-u32vector 40 0))) (gpu-prog-read-op g 0 opv) (u32vector-ref opv 25)))
         (steps (fxmax 2 n-steps)))
    (let-values (((x-buf blocks nops) (mtl-graph-inspect-residual-layers g)))
      (let* ((nl     (vector-length blocks))
             (sl     (fxmax 0 (fxmin (fx- nl 1) steer-layer)))
             (op-mid (cdr (vector-ref blocks sl)))
             (cin    (make-s32vector 1 0))
             (cout   (make-s32vector 1 -1))
             (st4    (make-u32vector 4 0))
             (h-root (make-f32vector hdim 0.0))
             (samps  (make-vector (fx- steps 1) #f))
             (v-bad  (make-f32vector hdim 0.0))
             (toks   '()))
        (let lp ((s 0) (ct (vector-ref sess 7)))
          (when (fx< s steps)
            (let ((pos (gpu-prog-pos g)))
              (s32vector-set! cin 0 ct)
              (gpu-prog-begin-wave! g cin 1 0 #f)
              (gpu-prog-wait-ticket! g (graph-tape-submit-range! tenc 0 op-mid 1 pos 0 0))
              (let ((hv (make-f32vector hdim 0.0)))
                (gpu-prog-read-f32! g x-buf 0 hv hdim)
                (if (fx= s 0) (set! h-root hv) (vector-set! samps (fx- s 1) hv)))
              (gpu-prog-wait-ticket! g (graph-tape-submit-range! tenc op-mid nops 1 pos 1 0))
              (gpu-prog-end-wave! g 1 1 1 cout st4)
              (let ((nt (s32vector-ref cout 0)))
                (vector-set! sess 7 nt)
                (set! toks (cons nt toks))
                (lp (fx+ s 1) nt)))))
        (let ((raw-n (edvm-extract-dead-basin-direction! h-root samps v-bad)))
          (values raw-n v-bad (reverse toks)))))))

;; Atomic zero-token GDN+KV lineage slot rewind followed by norm-preserving
;; white-box orthogonal dead-basin repulsion injected directly into Metal GPU
;; `x-buf` at `steer-layer` across split tape `[0, op-mid) U [op-mid, nops)`.
;; Returns `(values rc escaped-toks rep-ok? pre-proj post-proj pre-norm post-norm restored-pos)`.
(def (mtl-graph-session-rewind-with-orthogonal-repulsion!
       sess (slot-id : :fixnum) (unified-floor : :fixnum)
       (steer-layer : :fixnum) (v-bad : :f32vector)
       alpha: (alpha : :flonum := 1.5)
       repel-steps: (repel-steps : :fixnum := 2)
       decode-steps: (decode-steps : :fixnum := 8))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-rewind-with-orthogonal-repulsion!: invalid session vector" sess))
  (let* ((g    (vector-ref sess 2))
         (tenc (vector-ref sess 14))
         (pool (mtl-graph-session-gdn-pool sess))
         (hdim (f32vector-length v-bad)))
    (let-values (((rc rpos _rep rtok) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (fx= rc 0))
        (values rc '() #f 0.0 0.0 0.0 0.0 rpos)
        (begin
          (vector-set! sess 7 rtok)
          (vector-set! sess 8 #t)
          (vector-set! sess 9 #f)
          (let-values (((x-buf blocks nops) (mtl-graph-inspect-residual-layers g)))
            (let* ((nl     (vector-length blocks))
                   (sl     (fxmax 0 (fxmin (fx- nl 1) steer-layer)))
                   (op-mid (cdr (vector-ref blocks sl))))
              (if (not (and (fx> op-mid 0) (fx< op-mid nops)))
                (values -2 '() #f 0.0 0.0 0.0 0.0 rpos)
                (let ((cin   (make-s32vector 1 0))
                      (cout  (make-s32vector 1 -1))
                      (st4   (make-u32vector 4 0))
                      (h-tmp (make-f32vector hdim 0.0))
                      (r-ok? #f) (pre0 0.0) (post0 0.0) (n0 0.0) (n1 0.0))
                  (let lp ((s 0) (ct rtok) (acc '()))
                    (if (fx>= s decode-steps)
                      (begin
                        (vector-set! sess 7 ct)
                        (values 0 (reverse acc) r-ok? pre0 post0 n0 n1 rpos))
                      (let ((pos (gpu-prog-pos g)))
                        (s32vector-set! cin 0 ct)
                        (gpu-prog-begin-wave! g cin 1 0 #f)
                        (if (fx< s repel-steps)
                          (begin
                            (gpu-prog-wait-ticket! g (graph-tape-submit-range! tenc 0 op-mid 1 pos 0 0))
                            (gpu-prog-read-f32! g x-buf 0 h-tmp hdim)
                            (let-values (((ok? pr po hn0 hn1)
                                          (edvm-apply-orthogonal-repulsion!
                                            h-tmp v-bad alpha renormalize?: #t extra-prompt-toks: 0)))
                              (when (fx= s 0)
                                (set! r-ok? ok?) (set! pre0 pr) (set! post0 po)
                                (set! n0 hn0) (set! n1 hn1))
                              (when ok? (gpu-prog-write-f32! g x-buf 0 h-tmp hdim)))
                            (gpu-prog-wait-ticket! g (graph-tape-submit-range! tenc op-mid nops 1 pos 1 0)))
                          (gpu-prog-wait-ticket! g (graph-tape-submit-range! tenc 0 nops 1 pos 1 0)))
                        (gpu-prog-end-wave! g 1 1 1 cout st4)
                        (let ((nt (s32vector-ref cout 0)))
                          (lp (fx+ s 1) nt (cons nt acc)))))))))))))))

;; Locate the top-1 LM-head argmax value buffer (`opv[6]`) on a compiled `gpu-program`.
(def (mtl-graph-find-lmhead-val-buf prog) => :fixnum
  (let ((nops (gpu-prog-op-count prog))
        (opv  (make-u32vector 40 0)))
    (:- (let lp ((i (fx- nops 1)))
          (if (fx< i 0) -1
            (begin
              (gpu-prog-read-op prog i opv)
              (if (fx= (u32vector-ref opv 0) +mg-op-lm-head-argmax+)
                (u32vector-ref opv 6)
                (lp (fx- i 1))))))
        :fixnum)))

;; Strictly bounded orthogonal repulsion escape loop (`1 <= max-retries <= 4`,
;; `alpha in [1.0, 2.5]`, zero added prompt tokens on every rewind).
;; Stops immediately once `(escaped-pred toks)` returns `#t` or at `max-retries`.
;; Returns `(values escaped? retries-used alpha-used toks pre-proj post-proj pre-norm post-norm restored-pos)`.
(def (mtl-graph-session-bounded-repulsion-escape!
       sess (slot-id : :fixnum) (unified-floor : :fixnum)
       (steer-layer : :fixnum) (v-bad : :f32vector) (escaped-pred : :procedure)
       max-retries: (max-r : :fixnum := 3)
       base-alpha: (alpha0 : :flonum := 1.5)
       alpha-step: (da : :flonum := 0.35)
       repel-steps: (rsteps : :fixnum := 2)
       decode-steps: (dsteps : :fixnum := 8))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-bounded-repulsion-escape!: invalid session vector" sess))
  (let ((cap (fxmax 1 (fxmin +max-repulsion-retries-cap+ max-r)))
        (a0  (flmax 1.0 (flmin 2.5 (exact->inexact alpha0))))
        (ds  (flmax 0.0 (exact->inexact da))))
    (let lp ((attempt 1) (cur-a a0) (last-toks '())
             (lp0 0.0) (lp1 0.0) (ln0 0.0) (ln1 0.0) (lpos 0))
      (if (fx> attempt cap)
        (values #f cap cur-a last-toks lp0 lp1 ln0 ln1 lpos)
        (let ((a-eff (flmax 1.0 (flmin 2.5 cur-a))))
          (let-values (((rc toks rep-ok? pr po n0 n1 rpos)
                        (mtl-graph-session-rewind-with-orthogonal-repulsion!
                          sess slot-id unified-floor steer-layer v-bad
                          alpha: a-eff repel-steps: rsteps decode-steps: dsteps)))
            (if (not (fx= rc 0))
              (values #f attempt a-eff toks pr po n0 n1 rpos)
              (if (and rep-ok? (escaped-pred toks))
                (values #t attempt a-eff toks pr po n0 n1 rpos)
                (if (fx>= attempt cap)
                  (values #f attempt a-eff toks pr po n0 n1 rpos)
                  (lp (fx+ attempt 1) (fl+ a-eff ds) toks pr po n0 n1 rpos))))))))))

;; Evaluate `B in [2, 16]` parallel `M-Cone` candidate continuation tokens in ONE
;; single Metal GPU wave, reading per-branch next tokens and top-1 logit values,
;; then atomically restoring the committed `GDN+KV` lineage slot (`post-pos == pre-pos`).
;; Returns `(values rc pred-toks top-vals best-idx wave-ms pre-pos post-pos)`.
(def (mtl-graph-session-eval-mcone-batch!
       sess (slot-id : :fixnum) (unified-floor : :fixnum) (cand-toks : :list))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-eval-mcone-batch!: invalid session vector" sess))
  (let* ((B    (length cand-toks))
         (g    (vector-ref sess 2))
         (tenc (vector-ref sess 14))
         (pool (mtl-graph-session-gdn-pool sess)))
    (if (not (and (fx>= B 2) (fx<= B +max-mcone-batch-width+)))
      (values -3 '() '() -1 0.0 0 0)
      (let-values (((rc0 pre-pos _ep0 rtok0) (gdn-pool-restore-slot! pool slot-id unified-floor)))
        (if (not (fx= rc0 0))
          (values rc0 '() '() -1 0.0 pre-pos pre-pos)
          (let* ((nops  (gpu-prog-op-count g))
                 (vbuf  (mtl-graph-find-lmhead-val-buf g))
                 (cin   (make-s32vector B 0))
                 (cout  (make-s32vector B -1))
                 (st4   (make-u32vector 4 0))
                 (vout  (make-f32vector B 0.0)))
            (let ilp ((xs cand-toks) (i 0))
              (when (pair? xs)
                (s32vector-set! cin i (car xs))
                (ilp (cdr xs) (fx+ i 1))))
            (let* ((t0 (host-clock-now-s))
                   (r0 (gpu-prog-begin-wave! g cin B 0 #f))
                   (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops B pre-pos 1 0) -1))
                   (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                   (r2 (if (fx= r1 0) (gpu-prog-end-wave! g B 1 1 cout st4) -1))
                   (t1 (host-clock-now-s))
                   (wms (fl* 1000.0 (fl- t1 t0))))
              (when (and (fx= r2 0) (fx>= vbuf 0))
                (gpu-prog-read-f32! g vbuf 0 vout B))
              ;; Atomically restore committed GDN+KV lineage (`post-pos == pre-pos`).
              (let-values (((rc1 post-pos _ep1 rtok1) (gdn-pool-restore-slot! pool slot-id unified-floor)))
                (vector-set! sess 7 rtok1)
                (vector-set! sess 8 #t)
                (vector-set! sess 9 #f)
                (if (not (and (fx= r2 0) (fx= rc1 0)))
                  (values (if (not (fx= r2 0)) r2 rc1) '() '() -1 wms pre-pos post-pos)
                  (let lp ((i 0) (pt '()) (tv '()) (bi 0) (bv -1.0e30))
                    (if (fx>= i B)
                      (values 0 (reverse pt) (reverse tv) bi wms pre-pos post-pos)
                      (let ((tk-i (s32vector-ref cout i))
                            (vl-i (f32vector-ref vout i)))
                        (lp (fx+ i 1) (cons tk-i pt) (cons vl-i tv)
                            (if (fl> vl-i bv) i bi)
                            (if (fl> vl-i bv) vl-i bv))))))))))))))

;; Compile a live `nd13` topic-sediment file into a certified UMA-bounded
;; `:clan/poo` `DynamicConfig` task-circuit plan.
(def (mtl-graph-session-compile-uma-circuit (sediment-path : :string)
                                            (full-mib : :flonum)
                                            (spine-frac : :flonum)
                                            uma-budget-mib: (uma-mib : :flonum := 4608.0)
                                            mass-target: (m-tgt : :flonum := 0.90)
                                            repulsion-alpha: (alpha : :flonum := 1.5)
                                            mcone-batch-width: (bw : :fixnum := 8))
  (let* ((raw     (call-with-input-file sediment-path read))
         (nl      (list-ref raw 3))
         (ne      (list-ref raw 4))
         (entries (list-ref raw 9))
         (l-vec   (if (pair? entries)
                    (list->vector (list-ref (car entries) 4))
                    (make-vector nl '())))
         (spine-m (fl* (exact->inexact full-mib) (exact->inexact spine-frac)))
         (exp-tot (fl* (exact->inexact full-mib) (fl- 1.0 (exact->inexact spine-frac))))
         (q4-em   (fl/ exp-tot (exact->inexact (fxmax 1 (fx* nl ne)))))
         (q2-em   (fl* q4-em 0.5))
         (plan    (edvm-compile-intent-task-circuit
                    l-vec ne spine-m q4-em q2-em
                    uma-budget-mib: uma-mib mass-target: m-tgt))
         (cfg     (edvm-synthesize-whitebox-dynamic-config
                    plan repulsion-alpha: alpha mcone-batch-width: bw)))
    (values plan cfg)))
