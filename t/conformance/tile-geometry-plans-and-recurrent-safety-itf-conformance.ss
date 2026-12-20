;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/tile_geometry_plans_and_recurrent_safety_spec.qnt`
;;; to REAL `kernel/s-tile-lang/geometry-plans.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/kernel/s-tile-lang/geometry-plans)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((br   (itf-int (jref st "br")))
                   (bc   (itf-int (jref st "bc")))
                   (hd   (itf-int (jref st "headDim")))
                   (bk   (itf-int (jref st "bk")))
                   (w    (itf-int (jref st "warps")))
                   (oreg (itf-int (jref st "oRegs")))
                   (cs   (itf-int (jref st "chunkSize")))
                   (rreg (itf-int (jref st "recurrentRegs")))
                   (unsafe? (eq? (jref st "unsafeSpill") #t))
                   (oa   (make-online-attention-plan br bc hd bk w))
                   (cr   (make-chunk-recurrent-plan hd cs (fxquotient rreg 4) w)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-oa-regs (online-attention-plan-o-acc-regs oa) oreg)
              (assert-eq! 'itf-cr-regs (chunk-recurrent-plan-state-regs-lane cr) rreg)
              ;; Row partition bijection check
              (let* ((row0 (online-attention-row-index oa (fx- w 1) (fx- (online-attention-plan-rows-per-warp oa) 1))))
                (assert-eq! 'itf-last-row row0 (fx- br 1))
                (let-values (((sg lr) (online-attention-row-owner oa row0)))
                  (assert-eq! 'itf-owner-sg sg (fx- w 1))
                  (assert-eq! 'itf-owner-lr lr (fx- (online-attention-plan-rows-per-warp oa) 1))))))
          states)))))

(def (run-boundary-probes!)
  ;; 1. online-attention-plan valid & fail-closed rejections
  (let ((oa (make-online-attention-plan 64 64 128 64 8)))
    (assert-eq! 'oa-rpw (online-attention-plan-rows-per-warp oa) 8)
    (assert-eq! 'oa-chunks-d (online-attention-plan-chunks-d oa) 2)
    (assert-eq! 'oa-regs (online-attention-plan-o-acc-regs oa) 32)
    ;; Bijection across all 64 rows
    (let lp ((r 0))
      (when (fx< r 64)
        (let-values (((sg lr) (online-attention-row-owner oa r)))
          (assert-eq! 'oa-bijection (online-attention-row-index oa sg lr) r))
        (lp (fx+ r 1))))
    ;; Out-of-bounds row-index & row-owner fail closed
    (assert-true! 'oa-neg-sg-rejects   (raises? (lambda () (online-attention-row-index oa -1 0))))
    (assert-true! 'oa-oob-sg-rejects   (raises? (lambda () (online-attention-row-index oa 8 0))))
    (assert-true! 'oa-neg-lr-rejects   (raises? (lambda () (online-attention-row-index oa 0 -1))))
    (assert-true! 'oa-oob-lr-rejects   (raises? (lambda () (online-attention-row-index oa 0 8))))
    (assert-true! 'oa-neg-row-rejects  (raises? (lambda () (online-attention-row-owner oa -1))))
    (assert-true! 'oa-oob-row-rejects  (raises? (lambda () (online-attention-row-owner oa 64)))))

  ;; Invalid online-attention-plan geometries fail closed before grid construction
  (assert-true! 'oa-zero-br-rejects     (raises? (lambda () (make-online-attention-plan 0 64 128 64 8))))
  (assert-true! 'oa-zero-bc-rejects     (raises? (lambda () (make-online-attention-plan 64 0 128 64 8))))
  (assert-true! 'oa-zero-hd-rejects     (raises? (lambda () (make-online-attention-plan 64 64 0 64 8))))
  (assert-true! 'oa-zero-bk-rejects     (raises? (lambda () (make-online-attention-plan 64 64 128 0 8))))
  (assert-true! 'oa-zero-warps-rejects  (raises? (lambda () (make-online-attention-plan 64 64 128 64 0))))
  (assert-true! 'oa-unaligned-br-rejects (raises? (lambda () (make-online-attention-plan 12 64 128 64 4))))
  (assert-true! 'oa-unaligned-bc-rejects (raises? (lambda () (make-online-attention-plan 64 12 128 64 8))))
  (assert-true! 'oa-unaligned-bk-rejects (raises? (lambda () (make-online-attention-plan 64 64 120 12 8))))
  (assert-true! 'oa-indiv-warps-rejects (raises? (lambda () (make-online-attention-plan 64 64 128 64 6))))
  (assert-true! 'oa-indiv-bk-rejects    (raises? (lambda () (make-online-attention-plan 64 64 96 64 8))))
  (assert-true! 'oa-reg-spill-rejects   (raises? (lambda () (make-online-attention-plan 64 64 256 64 8))))

  ;; 2. chunk-recurrent-plan valid & fail-closed rejections
  (let ((cr (make-chunk-recurrent-plan 128 64 8 4)))
    (assert-eq! 'cr-tg (chunk-recurrent-plan-tg-threads cr) 128)
    (assert-eq! 'cr-regs (chunk-recurrent-plan-state-regs-lane cr) 32)
    (let-values (((c o) (chunk-recurrent-partition cr 135)))
      (assert-eq! 'cr-part-c c 2)
      (assert-eq! 'cr-part-o o 7)
      (assert-eq! 'cr-part-reconstruct (fx+ (fx* c 64) o) 135))
    (assert-true! 'cr-neg-t-rejects (raises? (lambda () (chunk-recurrent-partition cr -1)))))

  (assert-true! 'cr-zero-hd-rejects     (raises? (lambda () (make-chunk-recurrent-plan 0 64 8 4))))
  (assert-true! 'cr-zero-cs-rejects     (raises? (lambda () (make-chunk-recurrent-plan 128 0 8 4))))
  (assert-true! 'cr-zero-uf4-rejects    (raises? (lambda () (make-chunk-recurrent-plan 128 64 0 4))))
  (assert-true! 'cr-zero-warps-rejects  (raises? (lambda () (make-chunk-recurrent-plan 128 64 8 0))))
  (assert-true! 'cr-gt32-warps-rejects  (raises? (lambda () (make-chunk-recurrent-plan 128 64 8 33))))
  (assert-true! 'cr-reg-spill-rejects   (raises? (lambda () (make-chunk-recurrent-plan 128 64 9 4))))
  (assert-true! 'cr-regs-gt-hd-rejects  (raises? (lambda () (make-chunk-recurrent-plan 16 64 8 4))))
  (assert-true! 'cr-mod4-hd-rejects     (raises? (lambda () (make-chunk-recurrent-plan 130 64 8 4))))

  ;; 3. chunk-recurrent-affine-fold exact conservation + fail-closed non-finite checks
  (let* ((empty (chunk-recurrent-affine-fold '()))
         (folded (chunk-recurrent-affine-fold '((0.5 . 2.0) (0.5 . 3.0) (0.5 . 4.0))))
         ;; Exact step-by-step from h0=10.0:
         ;; h1 = 0.5*10 + 2 = 7; h2 = 0.5*7 + 3 = 6.5; h3 = 0.5*6.5 + 4 = 7.25
         (h-fold (+ (* (car folded) 10.0) (cdr folded))))
    (assert-eq! 'fold-empty-a (car empty) 1.0)
    (assert-eq! 'fold-empty-u (cdr empty) 0.0)
    (assert-true! 'fold-conserves (< (abs (- h-fold 7.25)) 1e-12)))
  (assert-true! 'fold-bad-pair-rejects (raises? (lambda () (chunk-recurrent-affine-fold '(not-a-pair)))))
  (assert-true! 'fold-nan-a-rejects    (raises? (lambda () (chunk-recurrent-affine-fold (list (cons +nan.0 1.0))))))
  (assert-true! 'fold-inf-u-rejects    (raises? (lambda () (chunk-recurrent-affine-fold (list (cons 0.5 +inf.0))))))
  (assert-true! 'fold-overflow-rejects (raises? (lambda () (chunk-recurrent-affine-fold '((1e200 . 1.0) (1e200 . 1.0))))))
  (emit-refute-probe! "boundary" "tile-geometry-plans-and-recurrent-safety:aligned-plans-row-bijection-reg-cap-and-finite-fold"))

(def (run-concurrency-probes!)
  (let ((threads
         (let lp ((i 0) (acc '()))
           (if (fx>= i 8)
             acc
             (lp (fx+ i 1)
                 (cons
                   (spawn
                     (lambda ()
                       (let jlp ((j 0))
                         (when (fx< j 50)
                           (let* ((oa (make-online-attention-plan 64 64 128 64 8))
                                  (cr (make-chunk-recurrent-plan 128 64 8 4))
                                  (f  (chunk-recurrent-affine-fold '((0.5 . 1.0) (0.25 . 2.0)))))
                             (assert-eq! 'conc-oa-regs (online-attention-plan-o-acc-regs oa) 32)
                             (assert-eq! 'conc-cr-regs (chunk-recurrent-plan-state-regs-lane cr) 32)
                             (assert-eq! 'conc-row (online-attention-row-index oa (fxmodulo j 8) (fxmodulo i 8))
                                         (fx+ (fx* (fxmodulo j 8) 8) (fxmodulo i 8)))
                             (assert-true! 'conc-fold (< (abs (- (+ (* (car f) 4.0) (cdr f)) 2.75)) 1e-12))
                             (assert-true! 'conc-spill-rej (raises? (lambda () (make-chunk-recurrent-plan 128 64 9 4)))))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "tile-geometry-plans-and-recurrent-safety:concurrent-8thread-plan-and-fold-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (unsafe? (eq? (jref st "unsafeSpill") #t))
               (rreg (itf-int (jref st "recurrentRegs"))))
          (when (or unsafe? (fx> rreg 32))
            (let* ((oa (make-online-attention-plan 64 64 128 64 8))
                   (spill-rej (raises? (lambda () (make-chunk-recurrent-plan 128 64 (fxquotient rreg 4) 4))))
                   (oob-rej   (raises? (lambda () (online-attention-row-owner oa 64))))
                   (nan-rej   (raises? (lambda () (chunk-recurrent-affine-fold (list (cons +nan.0 0.0)))))))
              (when (and spill-rej oob-rej nan-rej)
                (emit-refute-probe! "backward-refute" "tile-geometry-plans-and-recurrent-safety:attack:register-spill-oob-row-or-nonfinite-fold-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED rreg=" rreg)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi tile-geometry-plans-and-recurrent-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
