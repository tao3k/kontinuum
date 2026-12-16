;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/oracles/spec-and-looped-oracles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/oracles/spec-and-looped-oracles)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (cf-vec-close? a b eps)
  (and (fx= (vector-length a) (vector-length b))
       (let lp ((i 0))
         (cond ((fx>= i (vector-length a)) #t)
               ((<= (abs (- (vector-ref a i) (vector-ref b i))) eps) (lp (fx+ i 1)))
               (else #f)))))

(.def (SpecCoexecAndLoopedOraclesSpec. @ ConformanceFunflowSpec.)
  target-name:          "spec-coexec-and-looped-oracles-domain-and-involution-safety"
  source-path:          "models/oracles/spec-and-looped-oracles.ss"
  boundary-probe-id:    "spec-coexec-and-looped-oracles-domain-and-involution-safety:argmax-compact-fwht-loopcd-and-coexec-bounds"
  concurrency-probe-id: "spec-coexec-and-looped-oracles-domain-and-involution-safety:concurrent-8thread-fwht-loopcd-and-coexec-wave-storm"
  attack-probe-id:      "spec-coexec-and-looped-oracles-domain-and-involution-safety:attack:non-pow2-fwht-zero-hidden-or-zero-tpb-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((blk   (cf-jint (cf-jref st "fwhtBlock")))
           (w     (cf-jint (cf-jref st "fwhtWidth")))
           (h     (cf-jint (cf-jref st "hiddenDim")))
           (tpb   (cf-jint (cf-jref st "tpb")))
           (pos   (cf-jint (cf-jref st "curPos")))
           (unsat (cf-jbool (cf-jref st "unsatFlag"))))
      (cf-assert-true! "replay-pow2" (oracle-power-of-two? blk))
      (cf-assert-true! "replay-w-div" (and (fx> w 0) (fx= (fxmodulo w blk) 0)))
      (cf-assert-true! "replay-h-pos" (fx> h 0))
      (cf-assert-true! "replay-tpb-pos" (fx> tpb 0))
      (let* ((src   (make-vector w 1.0))
             (signs (make-vector w -1.0))
             (fwd   (oracle-fwht-signed src signs blk #f))
             (inv   (oracle-fwht-signed fwd signs blk #t))
             (sf    (make-vector h 2.0))
             (sr    (make-vector h 1.0))
             (cd    (oracle-looped-cd-hidden sf sr 0.5 #t))
             (r0    (vector 0.1 2.5 -0.3 1.0))
             (m0    (if unsat (vector #f #f #f #f) (vector #t #t #t #t)))
             (res   (oracle-spec-coexec-req
                      (vector r0) (vector m0) (vector) pos tpb 3 '()
                      0.0 1.0 0.0 0 1.0 0.0 0.0 42 0)))
        (cf-assert-true! "replay-fwht-inv" (cf-vec-close? src inv 1e-10))
        (cf-assert-eq! "replay-cd-len" (vector-length cd) h)
        (cf-assert-eq! "replay-unsat-parity" (vector-ref res 4) unsat))))

  boundary-check!:
  (lambda ()
    ;; 1. Domain validator predicates
    (cf-assert-true! "pow2-1" (oracle-power-of-two? 1))
    (cf-assert-true! "pow2-8" (oracle-power-of-two? 8))
    (cf-assert-false! "pow2-0" (oracle-power-of-two? 0))
    (cf-assert-false! "pow2-neg" (oracle-power-of-two? -4))
    (cf-assert-false! "pow2-3" (oracle-power-of-two? 3))
    (cf-assert-false! "pow2-6" (oracle-power-of-two? 6))
    (cf-assert-false! "pow2-flt" (oracle-power-of-two? 4.0))

    ;; 2. Fail-closed NaN-safe masked argmax (f32vector, vector, #f, u8vector, bool vector)
    (let ((fv (f32vector +nan.0 1.5 +inf.0 2.5 -inf.0 2.5))
          (vv (vector -1.0 3.0 2.0 3.0)))
      (cf-assert-eq! "argmax-f32-nomask" (oracle-masked-argmax-f32 fv #f) 3)
      (cf-assert-eq! "argmax-f32-u8mask" (oracle-masked-argmax-f32 fv (u8vector 1 1 1 0 1 0)) 1)
      (cf-assert-eq! "argmax-vec-boolmask" (oracle-masked-argmax-f32 vv (vector #t #f #t #t)) 3)
      (cf-assert-eq! "argmax-all-nan" (oracle-masked-argmax-f32 (vector +nan.0 +inf.0 -inf.0) #f) -1)
      (cf-assert-eq! "argmax-empty-mask" (oracle-masked-argmax-f32 vv (u8vector 0 0 0 0)) -1)
      (cf-assert-rejects! "argmax-bad-logits" (lambda () (oracle-masked-argmax-f32 '(1.0 2.0) #f)))
      (cf-assert-rejects! "argmax-bad-mask" (lambda () (oracle-masked-argmax-f32 vv 'bad-mask))))

    ;; 3. Selective logits compaction
    (let-values (((idxs rows)
                  (oracle-selective-logits-compact
                    (vector '#(10) '#(20) '#(30) '#(40))
                    (vector #f #t #f #t))))
      (cf-assert-true! "compact-idxs" (equal? idxs '#(1 3)))
      (cf-assert-true! "compact-rows" (equal? rows '#(#(20) #(40)))))
    (let-values (((idxs2 rows2)
                  (oracle-selective-logits-compact (vector '#(1) '#(2)) (vector #t))))
      (cf-assert-true! "compact-short-want" (and (equal? idxs2 '#(0)) (equal? rows2 '#(#(1))))))

    ;; 4. Signed FWHT Hadamard involution & domain guards
    (let* ((x (vector 1.0 -2.0 0.5 3.5 -1.5 2.0 0.25 -0.75))
           (s (vector 1.0 -1.0 1.0 1.0 -1.0 1.0 -1.0 -1.0))
           (f1 (oracle-fwht-signed x s 4 #f))
           (i1 (oracle-fwht-signed f1 s 4 #t))
           (f2 (oracle-fwht-signed x #f 8 #f))
           (i2 (oracle-fwht-signed f2 #f 8 #t)))
      (cf-assert-true! "fwht-signed-inv-4" (cf-vec-close? x i1 1e-10))
      (cf-assert-true! "fwht-unsigned-inv-8" (cf-vec-close? x i2 1e-10))
      (cf-assert-false! "fwht-fwd-changes" (cf-vec-close? x f1 1e-6))
      (cf-assert-rejects! "fwht-block-zero" (lambda () (oracle-fwht-signed x s 0 #f)))
      (cf-assert-rejects! "fwht-block-nonpow2" (lambda () (oracle-fwht-signed x s 3 #f)))
      (cf-assert-rejects! "fwht-width-indivisible" (lambda () (oracle-fwht-signed (vector 1.0 2.0 3.0) #f 2 #f)))
      (cf-assert-rejects! "fwht-short-signs" (lambda () (oracle-fwht-signed x (vector 1.0 1.0) 4 #f))))

    ;; 5. LoopCD-Hidden exact formula + RMS preservation + domain guards
    (let* ((sf (vector 2.0 4.0 6.0 8.0))
           (sr (vector 1.0 2.0 3.0 4.0))
           (no-rms (oracle-looped-cd-hidden sf sr 0.5 #f))
           (wi-rms (oracle-looped-cd-hidden sf sr 0.5 #t)))
      (cf-assert-true! "loopcd-no-rms-exact" (cf-vec-close? no-rms (vector 2.5 5.0 7.5 10.0) 1e-10))
      (cf-assert-true! "loopcd-rms-preserves-norm" (cf-vec-close? wi-rms sf 1e-6))
      (cf-assert-rejects! "loopcd-empty" (lambda () (oracle-looped-cd-hidden (vector) (vector) 0.5 #t)))
      (cf-assert-rejects! "loopcd-len-mismatch" (lambda () (oracle-looped-cd-hidden sf (vector 1.0) 0.5 #t)))
      (cf-assert-rejects! "loopcd-nan-omega" (lambda () (oracle-looped-cd-hidden sf sr +nan.0 #t)))
      (cf-assert-rejects! "loopcd-inf-omega" (lambda () (oracle-looped-cd-hidden sf sr +inf.0 #f))))

    ;; 6. Speculative co-execution single request & wave batch invariance + guards
    (let* ((r0 (f32vector 0.1 5.0 0.2 0.0))
           (r1 (f32vector 0.1 0.2 6.0 0.0))
           (r2 (f32vector 4.0 0.2 0.1 0.0))
           (m-all (u8vector 1 1 1 1))
           (m-emp (u8vector 0 0 0 0))
           ;; Full accept of draft [1, 2] + bonus token 0
           (res-acc (oracle-spec-coexec-req
                      (vector r0 r1 r2) (vector m-all (vector #t #t #t #t) #f)
                      (vector 1 2) 5 4 3 '(2 1) 0.0 1.0 0.0 0 1.0 0.0 0.0 99 10))
           ;; Unsat on mask 0
           (res-uns (oracle-spec-coexec-req
                      (vector r0) (vector m-emp) (vector) 5 4 3 '()
                      0.0 1.0 0.0 0 1.0 0.0 0.0 99 10))
           ;; Draft pruned by EOS / OOB / next-mask-empty
           (res-prn (oracle-spec-coexec-req
                      (vector r0 r1 r2) (vector m-all m-all m-emp)
                      (vector 1 2) 0 4 3 '() 0.0 1.0 0.0 0 1.0 0.0 0.0 99 0))
           (res-eos (oracle-spec-coexec-req
                      (vector r0 r1) (vector m-all m-all)
                      (vector 3) 0 4 3 '() 0.0 1.0 0.0 0 1.0 0.0 0.0 99 0))
           ;; Wave batch invariance
           (spec0 (vector (vector r0 r1 r2) (vector m-all (vector #t #t #t #t) #f)
                          (vector 1 2) 5 4 3 '(2 1) 0.0 1.0 0.0 0 1.0 0.0 0.0 99 10))
           (spec1 (vector (vector r0) (vector m-emp) (vector) 5 4 3 '()
                          0.0 1.0 0.0 0 1.0 0.0 0.0 99 10))
           (wave  (oracle-spec-coexec-wave (vector spec0 spec1))))
      (cf-assert-true! "coexec-full-acc" (equal? (vector-ref res-acc 0) '#(1 2 0)))
      (cf-assert-eq! "coexec-eff-w" (vector-ref res-acc 1) 2)
      (cf-assert-eq! "coexec-keep-blks" (vector-ref res-acc 2) 2)
      (cf-assert-false! "coexec-not-unsat" (vector-ref res-acc 4))
      (cf-assert-true! "coexec-unsat-flag" (vector-ref res-uns 4))
      (cf-assert-true! "coexec-unsat-tok" (equal? (vector-ref res-uns 0) '#(-1)))
      (cf-assert-eq! "coexec-prn-next-empty" (vector-ref res-prn 1) 1)
      (cf-assert-eq! "coexec-prn-eos" (vector-ref res-eos 1) 0)
      (cf-assert-true! "wave-invariance-0" (equal? (vector-ref wave 0) res-acc))
      (cf-assert-true! "wave-invariance-1" (equal? (vector-ref wave 1) res-uns))

      ;; Fail-closed domain rejections
      (cf-assert-rejects! "coexec-zero-tpb"
        (lambda () (oracle-spec-coexec-req
                     (vector r0) (vector m-all) (vector) 0 0 3 '()
                     0.0 1.0 0.0 0 1.0 0.0 0.0 99 0)))
      (cf-assert-rejects! "coexec-neg-pos"
        (lambda () (oracle-spec-coexec-req
                     (vector r0) (vector m-all) (vector) -1 4 3 '()
                     0.0 1.0 0.0 0 1.0 0.0 0.0 99 0)))
      (cf-assert-rejects! "coexec-mask-len-mismatch"
        (lambda () (oracle-spec-coexec-req
                     (vector r0 r1) (vector m-all) (vector) 0 4 3 '()
                     0.0 1.0 0.0 0 1.0 0.0 0.0 99 0)))
      (cf-assert-rejects! "coexec-nan-temp"
        (lambda () (oracle-spec-coexec-req
                     (vector r0) (vector m-all) (vector) 0 4 3 '()
                     +nan.0 1.0 0.0 0 1.0 0.0 0.0 99 0)))
      (cf-assert-rejects! "wave-bad-spec-len"
        (lambda () (oracle-spec-coexec-wave (vector (vector 1 2 3)))))))

  worker-step!:
  (lambda (_ctx _tid iter)
    (let* ((x   (vector 1.0 -1.0 (exact->inexact (fx+ 1 iter)) 0.5))
           (s   (vector 1.0 -1.0 1.0 -1.0))
           (inv (oracle-fwht-signed (oracle-fwht-signed x s 4 #f) s 4 #t))
           (cd  (oracle-looped-cd-hidden x (vector 0.5 0.5 0.5 0.5) 0.25 #t)))
      (cf-assert-true! "conc-fwht-inv" (cf-vec-close? x inv 1e-10))
      (cf-assert-eq! "conc-cd-len" (vector-length cd) 4)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((blk (cf-jint (cf-jref final-st "fwhtBlock")))
          (h   (cf-jint (cf-jref final-st "hiddenDim")))
          (tpb (cf-jint (cf-jref final-st "tpb"))))
      (when (or (not (oracle-power-of-two? blk)) (fx<= h 0) (fx<= tpb 0))
        (cf-assert-rejects! "attack-non-pow2-fwht"
          (lambda () (oracle-fwht-signed (vector 1.0 2.0 3.0 4.0) #f blk #f)))
        (cf-assert-rejects! "attack-zero-hidden-cd"
          (lambda () (oracle-looped-cd-hidden (vector) (vector) 0.5 #t)))
        (cf-assert-rejects! "attack-zero-tpb-coexec"
          (lambda () (oracle-spec-coexec-req
                       (vector (vector 1.0 2.0)) (vector #f) (vector) 0 tpb 1 '()
                       0.0 1.0 0.0 0 1.0 0.0 0.0 1 0)))))))

(def (main . args)
  (conformance-funflow-main! SpecCoexecAndLoopedOraclesSpec. args))
