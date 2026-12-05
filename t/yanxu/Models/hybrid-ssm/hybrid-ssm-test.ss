;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .@)
        (only-in "../../../../init.ss" Models)
        "../../../../models/hybrid-ssm/types.ss")
(export models-hybrid-ssm-test)

(def models-hybrid-ssm-test
  (test-suite "Models.hybrid-ssm Gated DeltaNet SSM + GQA + MoE POO Mixins (ADR-0025)"
    (test-case "Orthogonal C4 mixins compose Gated DeltaNet, Hybrid GQA+QK-Norm, and Sparse MoE"
      (let* ((hs (.get Models hybrid-ssm))
             (dn (.get hs GatedDeltaNetSpec.))
             (hg (.get hs HybridDeltaNetGQASpec.))
             (hm (.get hs HybridDeltaNetMoESpec.)))
        (check (.@ dn state-kind) => 'ssm-snapshot)
        (check (.@ dn attention-kind) => 'deltanet)
        (check (.@ dn ssm-checkpoint-policy) => 'block-boundary-cow)
        (check (.@ hg attention-kind) => 'hybrid-deltanet)
        (check (.@ hg has-qk-norm?) => #t)
        (check (.@ hm attention-kind) => 'hybrid-deltanet)
        (check (.@ hm state-kind) => 'ssm-snapshot)
        (check (.@ hm moe-routing-kind) => 'sigmoid-bias)))

    (test-case "Arbitrary layer schedules (incl. >64 layers), 64B-aligned layout math, and fail-closed validation"
      (let* ((hs (.get Models hybrid-ssm))
             (valid? (.get hs valid-layer-schedule?))
             (mk (.get hs build-deltanet-ssm-config))
             (snap-b (.get hs ssm-snapshot-bytes))
             (slab-b (.get hs hybrid-slab-bytes))
             ;; 80-layer 3:1 schedule proves zero 64-bit bitmask ceiling!
             (sched-80 (apply string-append (make-list 20 "SSSA")))
             (cfg-31 (mk 4 64 64 4 "SSSA"))
             (cfg-80 (mk 8 64 64 4 sched-80)))
        (check (valid? "SSSA") => #t)
        (check (valid? "SS") => #t)
        (check (valid? sched-80) => #t)
        (check (valid? "") => #f)
        (check (valid? "AAAA") => #f)
        (check (valid? "SSX") => #f)
        ;; Exact 64B-aligned snapshot & hybrid slab sizes
        (let ((sb (snap-b cfg-31))
              (tb-f32 (slab-b cfg-31 128 4 'f32))
              (tb-q8  (slab-b cfg-31 128 4 'q8_0))
              (tb-80  (slab-b cfg-80 256 16 'q8_0)))
          (check (= (modulo sb 64) 0) => #t)
          (check (= (modulo tb-f32 64) 0) => #t)
          (check (= (modulo tb-q8 64) 0) => #t)
          (check (= (modulo tb-80 64) 0) => #t)
          (check (> tb-f32 tb-q8) => #t)
          (check (> tb-80 0) => #t))
        ;; Fail-closed invalid schedule and conv_kernel < 2
        (check-exception (mk 4 64 64 4 "AAAA") true)
        (check-exception (mk 4 64 64 1 "SSSA") true)))))
