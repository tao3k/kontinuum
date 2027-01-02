;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `LeanPoo.FFI` Profile Certification & CUDA Policy Tests
;;; (`t/yanxu/Profiles/platforms/cuda-formal-policy-ffi-test.ss`).
;;; Exercises the direct FFI bridge (`csrc/ffi-proof-kernel.ss` ->
;;; `blind-proof-kernel-adapter` -> `profiles/platforms/cuda-formal-policy.ss`)
;;; with ZERO `dev/paper/` middleman!

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/profiles/platforms/cuda-formal-policy cfp.))

(export cuda-formal-policy-ffi-test)

(def cuda-formal-policy-ffi-test
  (test-suite "Profiles.platforms CUDA direct LeanPoo.FFI formal policy certification"

    (test-case "Docked LeanPoo.FFI microkernel certifies CUDA profile hierarchy, 1/5 closePending & digest"
      (dock-formal-proof-kernel-capability!)
      (let ((cert (cfp.cuda-profile-certify-policy!
                    max-batch: 12 max-spec-k: 4 page-size: 16 csrc-cuda-edits: 0)))
        (check (cfp.cuda-profile-formal-cert-admitted? cert) => #t)
        (check (fx> (cfp.cuda-profile-formal-cert-abi-version cert) 0) => #t)
        (check (cfp.cuda-profile-formal-cert-pending-mask cert) => #b00010)
        (check (cfp.cuda-profile-formal-cert-closed-mask cert) => #b11111)
        (check (cfp.cuda-profile-formal-cert-inheritance-order cert)
               => '("CudaHopperProfile." "CudaAdaProfile." "CudaPlatformBase."))
        (check (fx>= (string-length (cfp.cuda-profile-formal-cert-policy-digest cert)) 16) => #t))
      ;; Red-team adversarial policy (non-zero C edits or out-of-range batch) MUST fail closed!
      (let ((bad1 (cfp.cuda-profile-certify-policy! csrc-cuda-edits: 1))
            (bad2 (cfp.cuda-profile-certify-policy! max-batch: 16)))
        (check (cfp.cuda-profile-formal-cert-admitted? bad1) => #f)
        (check (cfp.cuda-profile-formal-cert-closed-mask bad1) => 0)
        (check (cfp.cuda-profile-formal-cert-admitted? bad2) => #f)
        (check (cfp.cuda-profile-formal-cert-closed-mask bad2) => 0)))

    (test-case "All 6 executable CUDA profile laws uphold injectivity, COW isolation, DRed & B x K admission"
      (let lp ((b 1))
        (when (fx<= b 12)
          (let ((sl (cfp.cuda-profile-multisess-graph-slot b)))
            (check (and (fx>= sl 4) (fx< sl 16)) => #t))
          (lp (fx+ b 1))))
      (check (cfp.cuda-profile-multisess-graph-slot 0) => 0)
      (check (cfp.cuda-profile-multisess-graph-slot 13) => 0)
      (check (cfp.cuda-profile-paged-kv-addr 7 535) => (+ (* 7 16) 7))
      (check (cfp.cuda-profile-paged-cow-action 0 10) => 3)
      (check (cfp.cuda-profile-paged-cow-action 1 0) => 0)
      (check (cfp.cuda-profile-paged-cow-action 2 1) => 1)
      (check (cfp.cuda-profile-paged-cow-action 2 0) => 2)
      (check (cfp.cuda-profile-dred-epoch-admit? 3 3) => #t)
      (check (cfp.cuda-profile-dred-epoch-admit? 2 3) => #f)
      (check (cfp.cuda-profile-dred-epoch-admit? 0 0) => #f)
      (check (cfp.cuda-profile-batch-kernel-route 1) => 0)
      (check (cfp.cuda-profile-batch-kernel-route 4) => 1)
      (check (cfp.cuda-profile-batch-kernel-route 12) => 2)
      (check (cfp.cuda-profile-batch-kernel-route 13) => 3)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 4 3 12 13) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 3 4 12 13) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 4 4 12 13) => #f)
      (check (cfp.cuda-profile-dynamic-batch-admit? 16 16) => #t)
      (check (cfp.cuda-profile-dynamic-batch-admit? 17 16) => #f)
      ;; Combined LeanPoo.FFI + s-tile-lang +cuda dual certification & dynamic L2/M16 routing
      (let* ((phys (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
             (r4   (cfp.cuda-profile-stile-tile-route 4 32 737280 phys))
             (r8   (cfp.cuda-profile-stile-tile-route 8 64 737280 phys))
             (r12  (cfp.cuda-profile-stile-tile-route 12 96 737280 phys))
             (ok-cst (gpu-dsl-unit portable #t
                       (kernel k_dual_ok (((device float*) Y (buffer 0)) (uint tid thread_index_in_threadgroup))
                         (tg-array float s 256)
                         (set! (ref s tid) (f 1.0))
                         (tg-barrier)
                         (set! (ref Y tid) (ref s tid)))))
             (bad-cst (gpu-dsl-unit portable #t
                        (kernel k_dual_bad (((device float*) Y (buffer 0)) (uint tid thread_index_in_threadgroup))
                          (tg-array float s 4096)
                          (set! (ref s tid) (f 1.0))
                          (tg-barrier)
                          (set! (ref Y tid) (ref s tid))))))
        (check r4 => '(m4 . inline-l2-q5k))
        (check r8 => '(m8 . inline-l2-q5k))
        (check r12 => '(m16 . inline-l2-q5k))
        (let-values (((ok1 _p1 s1) (cfp.cuda-profile-certify-with-stile! ok-cst physics: phys)))
          (check ok1 => #t)
          (check (.@ s1 admitted?) => #t))
        (let-values (((ok2 _p2 s2) (cfp.cuda-profile-certify-with-stile! bad-cst physics: phys)))
          (check ok2 => #f)
          (check (.@ s2 admitted?) => #f))))))
