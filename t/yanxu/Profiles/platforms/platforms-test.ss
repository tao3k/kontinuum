;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Unit Tests for `Profiles.platforms` (`profiles/platforms/interface.ss`).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/profiles/inference-profiles/kernel-profile
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon)
(export platforms-test)

(def (find-spec specs op-key)
  (let lp ((xs specs))
    (cond
     ((null? xs) #f)
     ((eq? (staged-kernel-spec-op-key (car xs)) op-key) (car xs))
     (else (lp (cdr xs))))))

(def platforms-test
  (test-suite "Profiles.platforms"
    (test-case "macOS Apple Silicon platform POO KernelProfiles lower with bm=4 PTQ1_0 NR=4/2 geometry"
      (let* ((mod       (.get Profiles inference-profiles))
             (plat      (.get Profiles platforms))
             (lower-kp  (.get mod lower-kernel-profile))
             (d-hyb     (lower-kp (.get plat MacOSAppleSiliconHybridSsmKernelProfile.)))
             (d-ptq1    (lower-kp (.get plat MacOSAppleSiliconPtq1RawKernelProfile.)))
             (d-gqa     (lower-kp (.get plat MacOSAppleSiliconGqaKernelProfile.)))
             (d-q2t     (lower-kp (.get plat MacOSAppleSiliconQ2tKernelProfile.))))
        (check (kernel-profile-desc-backend d-hyb) => 'apple-metal)
        (check (kernel-profile-desc-backend d-ptq1) => 'apple-metal)
        (check (kernel-profile-desc-backend d-gqa) => 'apple-metal)
        (check (kernel-profile-desc-backend d-q2t) => 'apple-metal)
        (check (kernel-profile-desc-require-audit-0ulp? d-ptq1) => #t)
        ;; Stage XVI: PTQ1_0 multi-token kernels default to BM=4 (NR=4 GEMM/Multi, NR=2 SwiGLU)
        (let ((s-gemm   (find-spec (kernel-profile-desc-staged-specs d-ptq1) 'ptq1-gemm-bm-0ulp))
              (s-swiglu (find-spec (kernel-profile-desc-staged-specs d-ptq1) 'ptq1-fused-swiglu-bm-0ulp))
              (s-multi  (find-spec (kernel-profile-desc-staged-specs d-ptq1) 'ptq1-fused-multi-bm-0ulp)))
          (check (staged-kernel-spec? s-gemm) => #t)
          (check (staged-kernel-spec? s-swiglu) => #t)
          (check (staged-kernel-spec? s-multi) => #t)
          (check (staged-kernel-spec-bm s-gemm) => 4)
          (check (staged-kernel-spec-bm s-swiglu) => 4)
          (check (staged-kernel-spec-bm s-multi) => 4)
          (check (staged-kernel-spec-promotable? s-gemm) => #t)
          (check (staged-kernel-spec-promotable? s-swiglu) => #t)
          (check (staged-kernel-spec-promotable? s-multi) => #t))))

    (test-case "NVIDIA CUDA SM89/SM90 platform POO KernelProfiles lower with bm=4 PTQ1_0 geometry"
      (let* ((mod      (.get Profiles inference-profiles))
             (plat     (.get Profiles platforms))
             (lower-kp (.get mod lower-kernel-profile))
             (d-sm89   (lower-kp (.get plat CudaSm89KernelProfile.)))
             (d-sm90   (lower-kp (.get plat CudaSm90KernelProfile.))))
        (check (kernel-profile-desc-backend d-sm89) => 'cuda)
        (check (kernel-profile-desc-backend d-sm90) => 'cuda)
        (let ((s-gemm   (find-spec (kernel-profile-desc-staged-specs d-sm90) 'ptq1-gemm-bm-0ulp))
              (s-swiglu (find-spec (kernel-profile-desc-staged-specs d-sm90) 'ptq1-fused-swiglu-bm-0ulp))
              (s-multi  (find-spec (kernel-profile-desc-staged-specs d-sm90) 'ptq1-fused-multi-bm-0ulp)))
          (check (staged-kernel-spec? s-gemm) => #t)
          (check (staged-kernel-spec? s-swiglu) => #t)
          (check (staged-kernel-spec? s-multi) => #t)
          (check (staged-kernel-spec-bm s-gemm) => 4)
          (check (staged-kernel-spec-bm s-swiglu) => 4)
          (check (staged-kernel-spec-bm s-multi) => 4)))

    (test-case "Stage XVIII/XIX POO MOP-projected profiles match POO-lowered AOT platform descriptors bit-for-bit"
      (let* ((mod       (.get Profiles inference-profiles))
             (plat      (.get Profiles platforms))
             (lower-kp  (.get mod lower-kernel-profile))
             (d-ssm     (lower-kp (.get plat MacOSAppleSiliconSsmGqaKernelProfile.)))
             (d-amx     (lower-kp (.get plat MacOSAppleSiliconPtq1AmxKernelProfile.)))
             (d-s18     (lower-kp (.get plat MacOSAppleSiliconPtq1RooflineKernelProfile.)))
             (d-fast    (lower-kp (.get plat MacOSAppleSiliconPtq1FastKernelProfile.)))
             (d-hyb     (lower-kp (.get plat MacOSAppleSiliconHybridSsmKernelProfile.))))
        (check (length (kernel-profile-desc-staged-specs d-ssm)) => 5)
        (check (length (kernel-profile-desc-staged-specs d-amx)) => 6)
        (check (length (kernel-profile-desc-staged-specs d-s18)) => 7)
        (check (length (kernel-profile-desc-staged-specs d-fast)) => 6)
        (check (length (kernel-profile-desc-staged-specs d-hyb)) => 38)
        (check (kernel-profile-digest-fnv64 d-ssm) => (kernel-profile-digest-fnv64 +kernel-profile-apple8-ssm-gqa+))
        (check (kernel-profile-digest-fnv64 d-amx) => (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-amx+))
        (check (kernel-profile-digest-fnv64 d-s18) => (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-s18-roofline+))
        (check (kernel-profile-digest-fnv64 d-fast) => (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-x3-fast+))
        (check (kernel-profile-digest-fnv64 d-hyb) => (kernel-profile-digest-fnv64 +kernel-profile-apple8-hybrid-ssm+)))))))
