;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `certified-mimo-splitk-plan.ss`
;;; (Law 7 Unified Split-K GQA x Batch KV-Shared Collective Certified Super32).

(import :std/test
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan)

(export certified-mimo-splitk-plan-pure-pbt-test)

(def (%make-mock-splitk-gpu! fail-pso-box fail-alloc-after-box freed-box)
  (let ((next-bid 1)
        (next-pso 1)
        (alloc-cnt 0))
    (make-blind-gpu-device-capability
      'mock-mimo-splitk-gpu
      (lambda () 'mock-dev)
      (lambda (_d) (void))
      (lambda (_d nbytes kind)
        (if (= nbytes 0)
          (begin
            (set-box! freed-box (cons kind (unbox freed-box)))
            0)
          (begin
            (set! alloc-cnt (fx+ alloc-cnt 1))
            (if (and (unbox fail-alloc-after-box) (fx> alloc-cnt (unbox fail-alloc-after-box)))
              -1
              (let ((b next-bid)) (set! next-bid (fx+ b 1)) b)))))
      (lambda (_d _p _o _l) 1)
      (lambda (_d _bid _off _src _nb) 0)
      (lambda (_d _bid _off _dst _nb) 0)
      (lambda (_sd _sb _so _dd _db _do _nb) 0)
      (lambda (_d _slot _src _fm) 0)
      (lambda (_d _slot _fn _h0 _c0 _h1 _c1)
        (if (unbox fail-pso-box)
          -1
          (let ((p next-pso)) (set! next-pso (fx+ p 1)) p)))
      (lambda (_d _tape _nd) 1)
      (lambda (_d _tk) 1)
      (lambda (_d _tk) 0)
      (lambda (_d) (void)))))

(def certified-mimo-splitk-plan-pure-pbt-test
  (test-suite "certified-mimo-splitk-plan-pure-pbt"

    (test-case "q-per-tg-admission-and-exact-split-selection"
      ;; Exact Q per TG threshold (d <= 128 -> 16, else 8)
      (check (certified-mimo-exact-q-per-tg 64) => 16)
      (check (certified-mimo-exact-q-per-tg 128) => 16)
      (check (certified-mimo-exact-q-per-tg 256) => 8)
      (check (certified-mimo-exact-q-per-tg 512) => 8)
      ;; Split-K admission gate (B >= 1 and seq >= 1024)
      (check (certified-mimo-use-splitk? 0 2048) => #f)
      (check (certified-mimo-use-splitk? 1 1023) => #f)
      (check (certified-mimo-use-splitk? 1 1024) => #t)
      (check (certified-mimo-use-splitk? 4 4096) => #t)
      ;; Exact splits: seq <= 256 -> 1
      (check (certified-mimo-select-exact-splits 256 4 4 1 128) => 1)
      ;; seq in (256..1024]: hit want = 2, 4, 8 and seq/128 clamp
      (check (certified-mimo-select-exact-splits 1024 16 4 1 128) => 2)
      (check (certified-mimo-select-exact-splits 1024 8 4 1 128) => 4)
      (check (certified-mimo-select-exact-splits 1024 2 4 1 128) => 8)
      (check (certified-mimo-select-exact-splits 384 2 4 1 128) => 3)
      ;; seq > 1024: target-tgs = 128 when qptg <= 8 and seq >= 2048, else 64
      ;; hit want = 2, 4, 8, 16
      (check (certified-mimo-select-exact-splits 2048 16 8 8 256) => 2)   ;; base=128 >= 128
      (check (certified-mimo-select-exact-splits 2048 16 8 2 256) => 4)   ;; base=32, 4*32>=128
      (check (certified-mimo-select-exact-splits 2048 8 8 2 256) => 8)    ;; base=16, 8*16>=128
      (check (certified-mimo-select-exact-splits 2048 4 4 1 256) => 16)   ;; base=4, else 16
      ;; seq = 1536 with d = 128 (target = 64), cap by seq/128 = 12
      (check (certified-mimo-select-exact-splits 1536 2 4 1 128) => 12))

    (test-case "mid-splits-selection-and-bounds"
      ;; n-mid <= 1 -> 1
      (check (certified-mimo-select-mid-splits 0 4 4 1 256) => 1)
      (check (certified-mimo-select-mid-splits 1 4 4 1 256) => 1)
      ;; target = 48 when head-dim >= 512, else 64; hit want = 1, 2, 4, 8
      (check (certified-mimo-select-mid-splits 256 48 4 1 512) => 1)  ;; base=48 >= 48
      (check (certified-mimo-select-mid-splits 256 24 4 1 512) => 2)  ;; 2*24 >= 48
      (check (certified-mimo-select-mid-splits 256 12 4 1 512) => 4)  ;; 4*12 >= 48
      (check (certified-mimo-select-mid-splits 256 4 4 1 512) => 8)   ;; else 8
      ;; head-dim = 256 (target = 64): base = 48 < 64 -> want = 2
      (check (certified-mimo-select-mid-splits 256 48 4 1 256) => 2)
      ;; cap-blks clamp: n-mid = 32 -> 32/16 = 2 <= want=8
      (check (certified-mimo-select-mid-splits 32 2 4 1 256) => 2)
      ;; Never exceeds +certified-mimo-max-mid-splits+ (15) or 8
      (check (fx<= (certified-mimo-select-mid-splits 10000 1 1 1 128)
                   +certified-mimo-max-mid-splits+) => #t))

    (test-case "bundle-resolve-prepare-wave-emit-layer-and-free"
      (let* ((fail-pso (box #f))
             (fail-alloc (box #f))
             (freed (box '()))
             (cap (%make-mock-splitk-gpu! fail-pso fail-alloc freed)))
        (with-blind-gpu-device-capability
          cap
          (lambda ()
            (let ((prog (gpu-prog-create #f 4096)))
              ;; 1. Resolve without layers -> no scratch allocated
              (let ((b0 (certified-mimo-bundle-resolve! prog 0 4 16 128 #f)))
                (check (certified-mimo-splitk-bundle-part-o-bid b0) => -1)
                (check (certified-mimo-splitk-bundle-scratch-bytes b0) => 0)
                ;; Prepare wave on no-scratch bundle stays #f
                (check (certified-mimo-bundle-prepare-wave! b0 1 2048 64 4 4 16 4 128) => #f)
                (check (certified-mimo-splitk-bundle-active-splitk? b0) => #f))
              ;; 2. Resolve with layers -> exact scratch bytes
              (let ((b (certified-mimo-bundle-resolve! prog 0 4 16 128 #t)))
                (check (fx>= (certified-mimo-splitk-bundle-part-o-bid b) 0) => #t)
                (check (fx>= (certified-mimo-splitk-bundle-part-ml-bid b) 0) => #t)
                (check (certified-mimo-splitk-bundle-scratch-bytes b)
                       => (fx+ (fx* 4 16 16 128 4) (fx* 4 16 16 8)))
                ;; Toggle #f -> #t when seq-len >= 1024
                (check (certified-mimo-bundle-prepare-wave! b 1 2048 64 4 4 16 4 256) => #t)
                (check (certified-mimo-splitk-bundle-active-splitk? b) => #t)
                ;; Alternating dyadic classes B = 2, 4, 8, 16 NEVER triggers false rebuild!
                (check (certified-mimo-bundle-prepare-wave! b 2 2048 64 4 4 16 4 256) => #f)
                (check (certified-mimo-bundle-prepare-wave! b 4 2048 64 4 4 16 4 256) => #f)
                (check (certified-mimo-bundle-prepare-wave! b 8 2048 64 4 4 16 4 256) => #f)
                (check (certified-mimo-bundle-prepare-wave! b 16 2048 64 4 4 16 4 256) => #f)
                (check (certified-mimo-bundle-prepare-wave! b 1 2048 64 4 4 16 4 256) => #f)
                ;; Growing n-mid changes p-mid for class 0 -> triggers rebuild #t!
                (check (certified-mimo-bundle-prepare-wave! b 1 2048 256 4 4 16 4 256) => #t)
                ;; Dropping seq-len < 1024 toggles #t -> #f
                (check (certified-mimo-bundle-prepare-wave! b 1 512 16 4 4 16 4 256) => #t)
                (check (certified-mimo-splitk-bundle-active-splitk? b) => #f)
                ;; Re-enable Split-K for emit-layer! tests
                (certified-mimo-bundle-prepare-wave! b 2 2048 256 4 4 16 4 256)
                (let* ((emitted (box '()))
                       (col (create-tape-patch-collector))
                       (emit-tg!
                         (lambda (pso gx gy gz bx by bz bufs imms)
                           (set-box! emitted (cons (list pso gx gy gz (length bufs) (length imms))
                                                   (unbox emitted)))
                           (fx* (length (unbox emitted)) 256))))
                  ;; Unsupported head-dim 64 -> returns 0 (both exact and certified)
                  (check (certified-mimo-emit-layer!
                           b prog col emit-tg! 2 16 4 64 4096 128 0 1 1 0 0
                           0.0 1e9 0 1 2 3 4 5 6 7 8 9)
                         => 0)
                  (check (certified-mimo-emit-layer!
                           b prog col emit-tg! 2 16 4 64 4096 128 0 1 1 0 0
                           0.01 3.0 100 1 2 3 4 5 6 7 8 9)
                         => 0)
                  ;; Exact path with P > 1 emits exact + reduce (2 dispatches) and patches col
                  (check (certified-mimo-emit-layer!
                           b prog col emit-tg! 2 16 4 256 4096 128 0 1 1 0 0
                           0.0 1e9 0 1 2 3 4 5 6 7 8 9)
                         => 1)
                  (check (length (unbox emitted)) => 2)
                  (check (certified-mimo-splitk-bundle-exact-waves b) => 1)
                  (check (length (tape-patch-collector-batch-rev col)) => 2)
                  ;; Exact path with P == 1 emits 1 dispatch (no reduce)
                  (set! (certified-mimo-splitk-bundle-active-p-ex b) 1)
                  (set-box! emitted '())
                  (check (certified-mimo-emit-layer!
                           b prog #f emit-tg! 1 16 4 128 4096 128 0 1 1 0 0
                           0.0 1e9 0 1 2 3 4 5 6 7 8 9)
                         => 1)
                  (check (length (unbox emitted)) => 1)
                  ;; Certified 3-stage path emits Stage A + Stage B (gz=Pm) + Stage C (Ptot=Pm+1)
                  (set-box! emitted '())
                  (tape-patch-collector-reset! col)
                  (let ((want-pm (certified-mimo-splitk-bundle-active-p-mid b)))
                    (check (fx< want-pm +certified-mimo-max-mid-splits+) => #t)
                    (check (certified-mimo-emit-layer!
                             b prog col emit-tg! 2 16 4 512 4096 128 0 1 1 0 0
                             0.01 3.0 120 1 2 3 4 5 6 7 8 9)
                           => 1)
                    ;; emitted is reversed: (StageC StageB StageA)
                    (let ((evs (reverse (unbox emitted))))
                      (check (length evs) => 3)
                      ;; Stage B gz MUST equal Pm = active-p-mid (not inflated to 15 by fxmin->fxmax!)
                      (check (list-ref (cadr evs) 3) => want-pm))
                    (check (certified-mimo-splitk-bundle-unified-cert-tape? b) => #t)
                    (check (certified-mimo-splitk-bundle-coll-waves b) => 1)
                    (check (length (tape-patch-collector-batch-rev col)) => 3))
                  ;; Sticky unified-cert-tape? keeps 3-stage path even when eps-m = 0.0!
                  (set-box! emitted '())
                  (check (certified-mimo-emit-layer!
                           b prog #f emit-tg! 1 16 4 256 4096 128 0 1 1 0 0
                           0.0 1e9 0 1 2 3 4 5 6 7 8 9)
                         => 1)
                  (check (length (unbox emitted)) => 3)
                  (check (certified-mimo-splitk-bundle-coll-waves b) => 2))
                ;; Idempotent free!
                (certified-mimo-bundle-free! prog b)
                (let ((n-freed (length (unbox freed))))
                  (check n-freed => 2)
                  (certified-mimo-bundle-free! prog b)
                  (check (length (unbox freed)) => n-freed)))
              ;; 3. Error paths: PSO resolution failure (fresh lib-slot 1 bypasses PSO cache) and scratch alloc failure
              (set-box! fail-pso #t)
              (check (with-catch (lambda (_e) 'pso-err)
                                 (lambda () (certified-mimo-bundle-resolve! prog 1 1 4 128 #f) 'ok))
                     => 'pso-err)
              (set-box! fail-pso #f)
              (set-box! fail-alloc 0)
              (check (with-catch (lambda (_e) 'alloc-err)
                                 (lambda () (certified-mimo-bundle-resolve! prog 0 1 4 128 #t) 'ok))
                     => 'alloc-err)
              (gpu-prog-close! prog))))))))
