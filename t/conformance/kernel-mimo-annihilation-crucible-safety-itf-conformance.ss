;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/mimo-annihilation-silicon-crucible.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/mimo-annihilation-silicon-crucible)

(include "conformance-funflow-runner.ss")

(def (%str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx> nn hn)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((string=? (substring hay i (fx+ i nn)) needle) #t)
          (else (lp (fx+ i 1))))))))

(.def (KernelMimoAnnihilationCrucibleSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-mimo-annihilation-crucible-safety"
  source-path:          "kernel/tile-crucible/mimo-annihilation-silicon-crucible.ss"
  boundary-probe-id:    "kernel-mimo-annihilation-crucible-safety:bounds"
  concurrency-probe-id: "kernel-mimo-annihilation-crucible-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed 12-kernel registry & forced POO prototype
    (cf-assert-true!  "crucible-sealed" (mimo-annihilation-crucible-sealed?))
    (cf-assert-eq!    "proto-id"
                      (.@ MimoAnnihilationSiliconCrucible. identity)
                      'kernel/tile-crucible/mimo-annihilation-silicon-crucible)
    (for-each
      (lambda (k) (cf-assert-true! "k-known" (mimo-crucible-kernel-known? k)))
      '("mg_pack_q4_gpu_tile" "mg_mimo_qmm_q4gpu_m8" "mg_mimo_moe_subset_gate_b"
        "mg_coherent_ticket_handoff_b" "kont_ref_rmsnorm_256" "mg_rmsnorm_qmm_q4gpu_m8"
        "kont_super_envelope_build" "kont_ref_full_attn" "kont_super_annihilation_attn"
        "kont_gqa_super_envelope_build" "kont_gqa_ref_full_attn" "kont_gqa_super_annihilation_attn"))
    (cf-assert-false! "k-unk" (mimo-crucible-kernel-known? "unknown_kernel"))
    (cf-assert-false! "k-sym" (mimo-crucible-kernel-known? 'mg_mimo_qmm_q4gpu_m8))

    ;; 2. Shape validators exact boundaries
    (cf-assert-true!  "mimo-ok"      (mimo-dark-slot-shape-valid? 32 64 1 2 1))
    (cf-assert-true!  "mimo-ok-max"  (mimo-dark-slot-shape-valid? 2048 2048 2 8 25))
    (cf-assert-false! "mimo-n-align" (mimo-dark-slot-shape-valid? 33 64 1 2 1))
    (cf-assert-false! "mimo-k-align" (mimo-dark-slot-shape-valid? 32 65 1 2 1))
    (cf-assert-false! "mimo-bpri0"   (mimo-dark-slot-shape-valid? 32 64 0 2 1))
    (cf-assert-false! "mimo-beq"     (mimo-dark-slot-shape-valid? 32 64 2 2 1))
    (cf-assert-false! "mimo-bgt8"    (mimo-dark-slot-shape-valid? 32 64 2 9 1))
    (cf-assert-false! "mimo-it0"     (mimo-dark-slot-shape-valid? 32 64 1 2 0))

    (cf-assert-true!  "rms-ok"       (fused-rmsnorm-q4gpu-shape-valid? 32 64 1 1))
    (cf-assert-true!  "rms-ok-8"     (fused-rmsnorm-q4gpu-shape-valid? 64 128 8 5))
    (cf-assert-false! "rms-n-bad"    (fused-rmsnorm-q4gpu-shape-valid? 31 64 4 1))
    (cf-assert-false! "rms-k-bad"    (fused-rmsnorm-q4gpu-shape-valid? 32 63 4 1))
    (cf-assert-false! "rms-b0"       (fused-rmsnorm-q4gpu-shape-valid? 32 64 0 1))
    (cf-assert-false! "rms-b9"       (fused-rmsnorm-q4gpu-shape-valid? 32 64 9 1))
    (cf-assert-false! "rms-it0"      (fused-rmsnorm-q4gpu-shape-valid? 32 64 4 0))

    (cf-assert-true!  "sup-ok"       (super-affine-shape-valid? 4 4096 128 1 1 0 1))
    (cf-assert-false! "sup-b0"       (super-affine-shape-valid? 0 4096 128 1 1 0 1))
    (cf-assert-false! "sup-nkv0"     (super-affine-shape-valid? 4 0 128 1 1 0 1))
    (cf-assert-false! "sup-d0"       (super-affine-shape-valid? 4 4096 0 1 1 0 1))
    (cf-assert-false! "sup-sneg"     (super-affine-shape-valid? 4 4096 128 -1 1 0 1))
    (cf-assert-false! "sup-lneg"     (super-affine-shape-valid? 4 4096 128 1 -1 0 1))
    (cf-assert-false! "sup-wneg"     (super-affine-shape-valid? 4 4096 128 1 1 -1 1))
    (cf-assert-false! "sup-m0"       (super-affine-shape-valid? 4 4096 128 1 1 0 0))

    (cf-assert-true!  "gqa-ok"       (gqa-super-affine-shape-valid? 16 2 16384 128 2 2 3))
    (cf-assert-false! "gqa-hq0"      (gqa-super-affine-shape-valid? 0 2 1024 128 1 1 1))
    (cf-assert-false! "gqa-hkv0"     (gqa-super-affine-shape-valid? 16 0 1024 128 1 1 1))
    (cf-assert-false! "gqa-mod"      (gqa-super-affine-shape-valid? 15 2 1024 128 1 1 1))
    (cf-assert-false! "gqa-nkv0"     (gqa-super-affine-shape-valid? 16 2 0 128 1 1 1))
    (cf-assert-false! "gqa-d0"       (gqa-super-affine-shape-valid? 16 2 1024 0 1 1 1))
    (cf-assert-false! "gqa-sneg"     (gqa-super-affine-shape-valid? 16 2 1024 128 -1 1 1))
    (cf-assert-false! "gqa-it0"      (gqa-super-affine-shape-valid? 16 2 1024 128 1 1 0))

    ;; 3. Lock-free cached MSL emission contains all required kernels & returns cached instance
    (let ((msl1 (emit-mimo-and-fused-rmsnorm-msl))
          (msl2 (emit-mimo-and-fused-rmsnorm-msl)))
      (cf-assert-true! "msl-str"  (string? msl1))
      (cf-assert-true! "msl-eq"   (eq? msl1 msl2))
      (cf-assert-true! "msl-pack" (%str-contains? msl1 "mg_pack_q4_gpu_tile"))
      (cf-assert-true! "msl-mimo" (%str-contains? msl1 "mg_mimo_qmm_q4gpu_m8"))
      (cf-assert-true! "msl-fus"  (%str-contains? msl1 "mg_rmsnorm_qmm_q4gpu_m8"))
      (cf-assert-true! "msl-rms"  (%str-contains? msl1 "kont_ref_rmsnorm_256")))

    ;; 4. Fail-closed invalid-shape rejection on all 4 eval entrypoints (hermetic, pre-GPU)
    (let ((r1 (run-mimo-dark-slot-metal-eval N: 33 K: 64 B-pri: 2 B-tot: 8 iters: 1))
          (r2 (run-fused-rmsnorm-q4gpu-metal-eval N: 32 K: 64 B: 9 iters: 1))
          (r3 (run-super-affine-annihilation-metal-eval 0 4096 128 1 1 0 1))
          (r4 (run-gqa-super-affine-annihilation-metal-eval H-q: 15 H-kv: 2 N-kv: 1024 D: 128 iters: 1)))
      (cf-assert-false! "r1-ok" (hash-get r1 'ok?))
      (cf-assert-eq!    "r1-rs" (hash-get r1 'reason) 'invalid-shape)
      (cf-assert-false! "r2-ok" (hash-get r2 'ok?))
      (cf-assert-eq!    "r2-rs" (hash-get r2 'reason) 'invalid-shape)
      (cf-assert-false! "r3-ok" (hash-get r3 'ok?))
      (cf-assert-eq!    "r3-rs" (hash-get r3 'reason) 'invalid-shape)
      (cf-assert-false! "r4-ok" (hash-get r4 'ok?))
      (cf-assert-eq!    "r4-rs" (hash-get r4 'reason) 'invalid-shape))

    ;; 5. Deterministic GQA Q/K/V host seeding (kills inner dimension-loop mutants hermetically)
    (let-values (((qv kv vv) (crucible-seed-gqa-qkv-buffers 4 2 8 4)))
      (cf-assert-eq!   "gqa-q-len" (f32vector-length qv) 16)
      (cf-assert-true! "gqa-q0"    (= (f32vector-ref qv 0) 1.0))
      (cf-assert-true! "gqa-q1"    (= (f32vector-ref qv 1) -1.0))
      (cf-assert-true! "gqa-k0"    (> (f32vector-ref kv 0) 3.7))
      (cf-assert-true! "gqa-k1"    (< (f32vector-ref kv 1) -3.7))
      (cf-assert-true! "gqa-v0"    (> (f32vector-ref vv 0) 0.49))
      (cf-assert-true! "gqa-v1"    (> (f32vector-ref vv 1) 0.505)))
    (cf-assert-true! "gqa-seed-bad"
      (cf-rejects-error? (lambda () (crucible-seed-gqa-qkv-buffers 5 2 8 4)))))

  concurrency-check!:
  (lambda ()
    (let ((msl-ref (emit-mimo-and-fused-rmsnorm-msl)))
      (let ((threads
             (let lp ((i 0) (acc '()))
               (if (fx>= i 8)
                 acc
                 (lp (fx+ i 1)
                     (cons (spawn
                             (lambda ()
                               (let k ((j 0))
                                 (when (fx< j 25)
                                   (cf-assert-true! "c-sealed" (mimo-annihilation-crucible-sealed?))
                                   (cf-assert-true! "c-cache"  (eq? (emit-mimo-and-fused-rmsnorm-msl) msl-ref))
                                   (cf-assert-false! "c-gqa"   (gqa-super-affine-shape-valid? 15 2 1024 128 1 1 1))
                                   (k (fx+ j 1))))))
                           acc))))))
        (for-each thread-join! threads))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "kernelCount"))
          (bad? (cf-state-bool st "badShapeOrGqaModAdmitted"))
          (sld? (cf-state-bool st "crucibleSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 12)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! KernelMimoAnnihilationCrucibleSafetySpec. args))
