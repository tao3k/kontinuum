;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/hardware-timing.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing)

(include "conformance-funflow-runner.ss")

(def (%make-mock-op (fam : :symbol) (ep : :symbol))
  (.o op-family: fam
      epilogue-id: ep
      content-key: (list 'mock-hw-timing fam ep)
      pso-name: "k_mock"
      dtype-sym: 'fp16
      staged-weights: 1
      prologue-id: 'none
      bm: 16
      bn: 32
      tg-threads: 256
      softcap-default: 30.0
      .emit-ast: (lambda (_lowering)
                   '(kernel "k_mock" (((device float*) y (buffer 0))) (return)))))

(.def (KernelTileCrucibleHwTimingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-crucible-hw-timing-safety"
  source-path:          "kernel/tile-crucible/hardware-timing.ss"
  boundary-probe-id:    "kernel-tile-crucible-hw-timing-safety:bounds"
  concurrency-probe-id: "kernel-tile-crucible-hw-timing-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) dtype/family registries
    (cf-assert-true!  "ht-sealed"  (hardware-timing-sealed?))
    (cf-assert-true!  "dt-q4"      (hardware-timing-dtype-known? 'q4_0))
    (cf-assert-true!  "dt-q8"      (hardware-timing-dtype-known? 'q8_0))
    (cf-assert-true!  "dt-q2"      (hardware-timing-dtype-known? 'q2_lm64))
    (cf-assert-true!  "dt-fp16"    (hardware-timing-dtype-known? 'fp16))
    (cf-assert-false! "dt-unk"     (hardware-timing-dtype-known? 'int3))
    (cf-assert-false! "dt-num"     (hardware-timing-dtype-known? 4))
    (cf-assert-true!  "fm-pkv"     (hardware-timing-op-family-supported? 'paired-k-verify))
    (cf-assert-true!  "fm-gdn"     (hardware-timing-op-family-supported? 'recurrent-gdn))
    (cf-assert-true!  "fm-esa"     (hardware-timing-op-family-supported? 'epistemic-super-attention))
    (cf-assert-false! "fm-unk"     (hardware-timing-op-family-supported? 'unknown))
    (cf-assert-false! "fm-str"     (hardware-timing-op-family-supported? "paired-k-verify"))

    ;; 2. Real-data tensor seeders & FP32 auditor
    (cf-assert-eq! "sq-q4"   (u8vector-length (seed-real-quant-weights-u8 'q4_0 80)) 80)
    (cf-assert-eq! "sq-q8"   (u8vector-length (seed-real-quant-weights-u8 'q8_0 80)) 80)
    (cf-assert-eq! "sq-q2"   (u8vector-length (seed-real-quant-weights-u8 'q2_lm64 80)) 80)
    (cf-assert-eq! "sq-fp16" (u8vector-length (seed-real-quant-weights-u8 'fp16 32)) 64)
    (let ((f32-s (seed-real-f32-tensor-u8 32 amplitude: 0.75))
          (f32-p (seed-real-f32-tensor-u8 32 positive-only?: #t))
          (rp-s  (seed-real-rope-table-u8 32 #t))
          (rp-c  (seed-real-rope-table-u8 32 #f))
          (u32-i (seed-real-u32-indices-u8 32 16)))
      (cf-assert-eq! "f32-len" (u8vector-length f32-s) 128)
      (cf-assert-eq! "f32-pln" (u8vector-length f32-p) 128)
      (cf-assert-eq! "rp-slen" (u8vector-length rp-s) 128)
      (cf-assert-eq! "rp-clen" (u8vector-length rp-c) 128)
      (cf-assert-eq! "u32-len" (u8vector-length u32-i) 128)
      (let-values (((dig nz bad) (audit-f32-output-buffer-u8 f32-s)))
        (cf-assert-true! "aud-dig" (> dig 0))
        (cf-assert-eq!   "aud-nz"  nz 32)
        (cf-assert-eq!   "aud-bad" bad 0))
      ;; Inject IEEE-754 NaN (#x7FC00000 LE = 00 00 C0 7F) and verify auditor detects bad=1
      (u8vector-set! f32-s 0 0) (u8vector-set! f32-s 1 0)
      (u8vector-set! f32-s 2 #xC0) (u8vector-set! f32-s 3 #x7F)
      (let-values (((_d _nz bad2) (audit-f32-output-buffer-u8 f32-s)))
        (cf-assert-eq! "aud-nan" bad2 1)))
    ;; Fail-closed amplitude validation
    (cf-assert-true! "amp-0"   (cf-rejects-error? (lambda () (seed-real-f32-tensor-u8 16 amplitude: 0.0))))
    (cf-assert-true! "amp-neg" (cf-rejects-error? (lambda () (seed-real-f32-tensor-u8 16 amplitude: -1.0))))
    (cf-assert-true! "amp-nan" (cf-rejects-error? (lambda () (seed-real-f32-tensor-u8 16 amplitude: +nan.0))))
    (cf-assert-true! "amp-inf" (cf-rejects-error? (lambda () (seed-real-f32-tensor-u8 16 amplitude: +inf.0))))

    ;; 3. Deterministic mock blind-tape actuator + fail-closed constructor & xfer bounds
    (cf-assert-true! "mk-b0"   (cf-rejects-error? (lambda () (make-deterministic-mock-tape-actuator base-ns-per-dispatch: 0))))
    (cf-assert-true! "mk-ovhn" (cf-rejects-error? (lambda () (make-deterministic-mock-tape-actuator cb-commit-overhead-ns: -1))))
    (cf-assert-true! "mk-bc0"  (cf-rejects-error? (lambda () (make-deterministic-mock-tape-actuator bank-conflict-penalty: 0.0))))
    (cf-assert-true! "mk-bcn"  (cf-rejects-error? (lambda () (make-deterministic-mock-tape-actuator bank-conflict-penalty: +nan.0))))
    (let* ((act (make-deterministic-mock-tape-actuator))
           (p1  ((.@ act compile-pso!) "kernel void k(){}" "k"))
           (p2  ((.@ act compile-pso!) "kernel void k(){}" "k"))
           (b0  ((.@ act buf-alloc!) 256))
           (b1  ((.@ act buf-alloc!) 256))
           (b2  ((.@ act buf-alloc!) 256))
           (b3  ((.@ act buf-alloc!) 256))
           (b4  ((.@ act buf-alloc!) 256))
           (wbuf (make-u8vector 64 77))
           (rbuf (make-u8vector 64 0)))
      (cf-assert-true! "act-con"  (element? GpuTapeActuatorContract act))
      (cf-assert-eq!   "act-hlth" ((.@ act is-healthy)) 1)
      (cf-assert-eq!   "act-dedup" p1 p2)
      (cf-assert-eq!   "act-pemp" ((.@ act compile-pso!) "" "k") -1)
      (cf-assert-eq!   "act-pns"  ((.@ act compile-pso!) 123 "k") -1)
      (cf-assert-eq!   "act-a0"   ((.@ act buf-alloc!) 0) -1)
      (cf-assert-eq!   "act-wr"   ((.@ act buf-xfer!) b0 0 wbuf 64 1) 1)
      (cf-assert-eq!   "act-rd"   ((.@ act buf-xfer!) b0 0 rbuf 64 0) 1)
      (cf-assert-eq!   "act-rt"   (u8vector-ref rbuf 0) 77)
      (cf-assert-eq!   "act-badw" ((.@ act buf-xfer!) b0 0 wbuf 64 2) -1)
      (cf-assert-eq!   "act-nonv" ((.@ act buf-xfer!) b0 0 'bad 64 1) -1)
      (cf-assert-eq!   "act-oob"  ((.@ act buf-xfer!) b0 240 wbuf 64 1) -1)

      ;; 4. 32-word descriptor packing across all epilogues + CoW + dispatch_ns! + fail-closed
      (let* ((op-swi (%make-mock-op 'paired-k-verify 'swiglu))
             (op-arg (%make-mock-op 'paired-k-verify 'warp-argmax))
             (op-cls (%make-mock-op 'paired-k-verify 'closed-set-shortlist))
             (op-def (%make-mock-op 'paired-k-verify 'none))
             (op-gdn (%make-mock-op 'recurrent-gdn 'none))
             (op-esa (%make-mock-op 'epistemic-super-attention 'none))
             (ops-d  (pack-tile-op-dispatch-words! op-def p1 1 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()))
             (ops-g  (pack-tile-op-dispatch-words! op-gdn p1 1 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()))
             (ops-e  (pack-tile-op-dispatch-words! op-esa p1 1 64 64 (vector b0 b0) (vector b0) b1 b2 b3 b4 '())))
        (cf-assert-eq! "pk-swi" (u32vector-ref (pack-tile-op-dispatch-words! op-swi p1 1 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()) 1) 4)
        (cf-assert-eq! "pk-arg" (u32vector-ref (pack-tile-op-dispatch-words! op-arg p1 1 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()) 2) 5)
        (cf-assert-eq! "pk-cls" (u32vector-ref (pack-tile-op-dispatch-words! op-cls p1 1 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()) 1) 5)
        (cf-assert-eq! "pk-gdn" (u32vector-ref ops-g 25) 920)
        (cf-assert-eq! "pk-esa" (u32vector-ref ops-e 25) 8125)
        (cf-assert-true! "dp-std" (> ((.@ act dispatch-ns!) ops-d 1 2) 0))
        (cf-assert-true! "dp-cow" (> ((.@ act dispatch-ns!) ops-g 1 2) 0))
        (cf-assert-true! "dp-rot" (> ((.@ act dispatch-ns!) ops-e 2 1) 0))
        (cf-assert-eq!   "dp-0"   ((.@ act dispatch-ns!) ops-d 0 1) 0)
        ;; Fail-closed descriptor packing guards
        (cf-assert-true! "pk-npid" (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def -1 1 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()))))
        (cf-assert-true! "pk-b0"   (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def p1 0 64 64 (vector b0) (vector b0) b1 b2 b3 b4 '()))))
        (cf-assert-true! "pk-n0"   (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def p1 1 0 64 (vector b0) (vector b0) b1 b2 b3 b4 '()))))
        (cf-assert-true! "pk-k0"   (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def p1 1 64 0 (vector b0) (vector b0) b1 b2 b3 b4 '()))))
        (cf-assert-true! "pk-ew"   (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def p1 1 64 64 #() (vector b0) b1 b2 b3 b4 '()))))
        (cf-assert-true! "pk-ewu"  (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def p1 1 64 64 (vector b0) #() b1 b2 b3 b4 '()))))
        (cf-assert-true! "pk-nxb"  (cf-rejects-error? (lambda () (pack-tile-op-dispatch-words! op-def p1 1 64 64 (vector b0) (vector b0) -1 b2 b3 b4 '())))))
      (cf-assert-eq! "act-f1" ((.@ act buf-free!) b0) 0)
      (cf-assert-eq! "act-f2" ((.@ act buf-free!) b0) -1)

      ;; 5. make-metal-crucible-measure-fn fail-closed guards & stats contract
      (cf-assert-true! "mf-bact" (cf-rejects-error? (lambda () (make-metal-crucible-measure-fn actuator: 'bad))))
      (cf-assert-true! "mf-bpol" (cf-rejects-error? (lambda () (make-metal-crucible-measure-fn actuator: act fallback-policy: 'invalid))))
      (cf-assert-true! "mf-nwrm" (cf-rejects-error? (lambda () (make-metal-crucible-measure-fn actuator: act warmup-iters: -1))))
      (cf-assert-true! "mf-it0"  (cf-rejects-error? (lambda () (make-metal-crucible-measure-fn actuator: act timed-iters: 0))))
      (cf-assert-true! "mf-mr0"  (cf-rejects-error? (lambda () (make-metal-crucible-measure-fn actuator: act max-alloc-rot: 0))))
      (let-values (((mfn sfn) (make-metal-crucible-measure-fn actuator: act warmup-iters: 0 timed-iters: 1 max-alloc-rot: 2)))
        (let ((us (mfn (%make-mock-op 'paired-k-verify 'none) #f #f 1 32 32 1)))
          (cf-assert-true! "mf-us" (> us 0.0)))
        (let ((st (sfn)))
          (cf-assert-true! "mf-st" (element? MetalTimerStatsContract st))
          (cf-assert-eq!   "mf-rb" (.@ st verified-readbacks) 1)
          (cf-assert-eq!   "mf-hw" (.@ st hardware-dispatches) 1)
          (cf-assert-eq!   "mf-ps" (.@ st compiled-psos) 1)
          (cf-assert-true! "mf-up" (> (.@ st uploaded-bytes) 0))))))

  concurrency-check!:
  (lambda ()
    (let ((act (make-deterministic-mock-tape-actuator))
          (op  (%make-mock-op 'paired-k-verify 'none)))
      (let ((ts (let lp ((i 0) (acc '()))
                  (if (>= i 8) acc
                      (lp (+ i 1)
                          (cons (spawn
                                  (lambda ()
                                    (let run ((j 0))
                                      (when (< j 30)
                                        (unless (hardware-timing-sealed?)
                                          (error "concurrency: unsealed"))
                                        (let* ((v (seed-real-f32-tensor-u8 16))
                                               (ops (pack-tile-op-dispatch-words! op 10 1 32 32 #(100) #(100) 101 102 103 104 '())))
                                          (unless (and (= (u8vector-length v) 64) (= (u32vector-length ops) 32))
                                            (error "concurrency: size")))
                                        (run (+ j 1))))))
                                acc))))))
        (for-each thread-join! ts))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "supportedFamilyCount"))
          (bad? (cf-state-bool st "nanAmpOrBadTapeAdmitted"))
          (sld? (cf-state-bool st "hwTimingSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 3)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! KernelTileCrucibleHwTimingSafetySpec. args))
