;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-schedule/tile-descriptor-catalog.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-descriptor-catalog)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (TileDescriptorCatalogSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-descriptor-catalog-range-and-index-safety"
  source-path:          "kernel/tile-schedule/tile-descriptor-catalog.ss"
  boundary-probe-id:    "tile-descriptor-catalog-range-and-index-safety:bounds"
  concurrency-probe-id: "tile-descriptor-catalog-range-and-index-safety:p8-storm"
  attack-probe-id:      "tile-descriptor-catalog-range-and-index-safety:attack:inverted-batch-win"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((lo (cf-jint (cf-jref st "minBatch")))
           (hi (cf-jint (cf-jref st "maxBatch")))
           (tm (cf-jint (cf-jref st "tileM")))
           (tn (cf-jint (cf-jref st "tileN")))
           (sn (cf-jint (cf-jref st "stripeN")))
           (d  (make-algebraic-tile-descriptor
                 'compact-sram-mma-tiles 'replay-impl 'compact-sram-mma 'linear 'q4_0
                 "mg_replay_probe" tm tn 32 128
                 stripe-n: sn bank-pad: 4 staged-weights: 1 warps-per-tg: 4
                 min-batch: lo max-batch: hi)))
      (cf-assert-true! "replay-geom-ok" (tile-descriptor-geometry-valid? d))
      (cf-assert-true! "replay-no-inv" (tile-catalog-has-no-inverted-ranges? (list d)))
      (cf-assert-true! "replay-q4-no-pack" (tile-catalog-q4-gpu-excludes-pack? +q4-gpu-compute-ops+))))

  boundary-check!:
  (lambda ()
    ;; 1. Live production catalogs satisfy all invariants & elided the 4 inverted ranges
    (cf-assert-true! "baseline-valid" (tile-descriptor-catalog-valid? +baseline-fallback-tile-descriptors+))
    (cf-assert-true! "unified-valid" (tile-descriptor-catalog-valid? +unified-tile-descriptors+))
    (cf-assert-true! "q4-gpu-valid" (tile-descriptor-catalog-valid? +q4-gpu-tile-descriptors+))
    (cf-assert-true! "baseline-no-inv" (tile-catalog-has-no-inverted-ranges? +baseline-fallback-tile-descriptors+))
    (cf-assert-true! "unified-no-inv" (tile-catalog-has-no-inverted-ranges? +unified-tile-descriptors+))
    (cf-assert-true! "q4-no-pack" (tile-catalog-q4-gpu-excludes-pack? +q4-gpu-compute-ops+))
    (cf-assert-eq! "q4-desc-len" (length +q4-gpu-tile-descriptors+) (length +q4-gpu-compute-ops+))
    (cf-assert-false! "elided-q5k-sx" (tile-catalog-find-by-pso "mg_qmm_sx_q5_k_m8"))
    (cf-assert-false! "elided-hcup-sx" (tile-catalog-find-by-pso "mg_hc_up_sx_q6_k_m8"))
    ;; Exact lm-head q6_k compact-MMA min-batch thresholds (`m8` => 9, `m32` => 17, `m64` => 33)
    (let ((lm8  (tile-catalog-find-by-pso "mg_lmhead_camx_m8_q6_k"))
          (lm32 (tile-catalog-find-by-pso "mg_lmhead_camx_m32_q6_k"))
          (lm64 (tile-catalog-find-by-pso "mg_lmhead_camx_m64_q6_k")))
      (cf-assert-true! "lm8-exists" (tile-kernel-descriptor? lm8))
      (cf-assert-eq! "lm8-min-batch" (tile-kernel-descriptor-min-batch lm8) 9)
      (cf-assert-eq! "lm32-min-batch" (tile-kernel-descriptor-min-batch lm32) 17)
      (cf-assert-eq! "lm64-min-batch" (tile-kernel-descriptor-min-batch lm64) 33))

    ;; 2. O(1) PSO index and O(1) (op-kind, weight-dtype) index parity with linear scan
    (let ((d-fast (tile-catalog-find-by-pso "mg_moe_gu_camx_q4_0"))
          (d-lin  (tile-catalog-find-by-pso "mg_moe_gu_camx_q4_0" +baseline-fallback-tile-descriptors+)))
      (cf-assert-true! "pso-fast-hit" (tile-kernel-descriptor? d-fast))
      (cf-assert-true! "pso-lin-hit" (tile-kernel-descriptor? d-lin))
      (cf-assert-eq! "pso-fast-lin-eq" (tile-kernel-descriptor-pso-name d-fast) (tile-kernel-descriptor-pso-name d-lin))
      (cf-assert-false! "pso-miss-fast" (tile-catalog-find-by-pso "mg_nonexistent_pso"))
      (cf-assert-false! "pso-miss-lin" (tile-catalog-find-by-pso "mg_nonexistent_pso" +baseline-fallback-tile-descriptors+)))
    (cf-assert-rejects! "pso-empty-reject" (lambda () (tile-catalog-find-by-pso "")))
    (cf-assert-rejects! "pso-non-str-reject" (lambda () (tile-catalog-find-by-pso 'mg_moe_gu_camx_q4_0)))

    (for-each (lambda (pair-od)
                (let* ((op (car pair-od))
                       (dt (cdr pair-od))
                       (idx-hits (tile-catalog-lookup-op-dtype op dt))
                       (lin-hits (filter (lambda (d)
                                           (and (eq? (tile-kernel-descriptor-op-kind d) op)
                                                (eq? (tile-kernel-descriptor-weight-dtype d) dt)))
                                         +unified-tile-descriptors+)))
                  (cf-assert-eq! "idx-parity-len" (length idx-hits) (length lin-hits))
                  (cf-assert-true! "idx-non-empty" (fx> (length idx-hits) 0))))
              '((linear . q4_0) (gated-linear-unit . q8_0) (lm-head . q6_k) (moe-gate-up . iq4_xs)))
    (cf-assert-eq! "idx-miss-op" (tile-catalog-lookup-op-dtype 'unknown-op 'q4_0) '())
    (cf-assert-eq! "idx-miss-dt" (tile-catalog-lookup-op-dtype 'linear 'unknown-dt) '())
    (cf-assert-rejects! "idx-non-sym-op" (lambda () (tile-catalog-lookup-op-dtype "linear" 'q4_0)))
    (cf-assert-rejects! "idx-non-sym-dt" (lambda () (tile-catalog-lookup-op-dtype 'linear "q4_0")))

    ;; 3. assign-batch-ranges/strict boundary checks
    (cf-assert-eq! "ranges-plain" (assign-batch-ranges/strict '(1 2 4)) '((1 1 #f) (2 2 #f) (3 4 #f)))
    (cf-assert-eq! "ranges-paired" (assign-batch-ranges/strict '((1 . 16) (4 . 16) (8 . 8)))
                   '((1 1 16) (2 4 16) (5 8 8)))
    (cf-assert-rejects! "ranges-empty" (lambda () (assign-batch-ranges/strict '())))
    (cf-assert-rejects! "ranges-zero-bm" (lambda () (assign-batch-ranges/strict '(0 2))))
    (cf-assert-rejects! "ranges-non-inc" (lambda () (assign-batch-ranges/strict '(1 4 4))))
    (cf-assert-rejects! "ranges-desc" (lambda () (assign-batch-ranges/strict '(4 2))))
    (cf-assert-rejects! "ranges-bad-bn" (lambda () (assign-batch-ranges/strict '((1 . 0)))))

    ;; 4. Descriptor & catalog negative validation
    (let ((mk (lambda (pso tm tn sn tk tg warps sw lo hi)
                (make-algebraic-tile-descriptor
                  'f 'i 'compact-sram-mma 'linear 'q4_0 pso tm tn tk tg
                  stripe-n: sn staged-weights: sw warps-per-tg: warps
                  min-batch: lo max-batch: hi))))
      (for-each (lambda (bad)
                  (cf-assert-false! "bad-geom-rejected" (tile-descriptor-geometry-valid? bad))
                  (cf-assert-false! "bad-cat-rejected" (tile-descriptor-catalog-valid? (list bad))))
                (list
                  'not-a-desc
                  (mk "" 8 16 16 32 128 4 1 1 8)
                  (mk "p" 0 16 16 32 128 4 1 1 8)
                  (mk "p" 8 0 0 32 128 4 1 1 8)
                  (mk "p" 8 16 32 32 128 4 1 1 8)
                  (mk "p" 8 16 16 0 128 4 1 1 8)
                  (mk "p" 8 16 16 32 0 4 1 1 8)
                  (mk "p" 8 16 16 32 128 0 1 1 8)
                  (mk "p" 8 16 16 32 128 4 0 1 8)
                  (mk "p" 8 16 16 32 128 4 1 0 8)
                  (mk "p" 8 16 16 32 128 4 1 9 8))))
    (cf-assert-false! "empty-cat-rejected" (tile-descriptor-catalog-valid? '()))
    (cf-assert-false! "empty-no-inv-rejected" (tile-catalog-has-no-inverted-ranges? '()))
    (cf-assert-false! "empty-q4-ops-rejected" (tile-catalog-q4-gpu-excludes-pack? '()))
    (cf-assert-false! "pack-op-rejected" (tile-catalog-q4-gpu-excludes-pack? (list (.o op-kind: 'pack)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k   (fxmodulo (fx+ tid iter) 3))
           (pso (cond ((fx= k 0) "mg_moe_gu_camx_q4_0")
                      ((fx= k 1) "mg_lmhead_camx_m32_q6_k")
                      (else "mg_hc_dn_camx_m32_q8_0")))
           (d   (tile-catalog-find-by-pso pso)))
      (cf-assert-true! "w-pso-hit" (tile-kernel-descriptor? d))
      (cf-assert-true! "w-geom-ok" (tile-descriptor-geometry-valid? d))
      (cf-assert-true! "w-lookup-ok" (fx> (length (tile-catalog-lookup-op-dtype 'linear 'q4_0)) 0))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((lo (cf-jint (cf-jref final-st "minBatch")))
           (hi (cf-jint (cf-jref final-st "maxBatch")))
           (tm (cf-jint (cf-jref final-st "tileM")))
           (tn (cf-jint (cf-jref final-st "tileN")))
           (sn (cf-jint (cf-jref final-st "stripeN")))
           (bad (make-algebraic-tile-descriptor
                  'f 'i 'compact-sram-mma 'linear 'q4_0 "mg_attack_inv"
                  tm tn 32 128 stripe-n: sn min-batch: lo max-batch: hi)))
      (cf-assert-false! "attack-geom-invalid" (tile-descriptor-geometry-valid? bad))
      (cf-assert-false! "attack-inv-range" (tile-catalog-has-no-inverted-ranges? (list bad)))
      (cf-assert-false! "attack-pack-rejected" (tile-catalog-q4-gpu-excludes-pack? (list (.o op-kind: 'pack)))))))

(def (main . args)
  (conformance-funflow-main! TileDescriptorCatalogSpec. args))
