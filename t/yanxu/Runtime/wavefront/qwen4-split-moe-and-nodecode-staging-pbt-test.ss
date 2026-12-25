;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Verification Suite for:
;;;   1. Dynamic `Qwen4MoeUncensoredModelProfile.` (`AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF`)
;;;      POO profile inheritance, catalog resolution, and zero-hardcoding metadata,
;;;   2. Split Gate+Up multi-quant dtype admissibility (`IQ4_XS`/`Q4_K`/`Q5_K`/`Q6_K`/`Q8_0`/`Q4_0`/`Q5_0`),
;;;   3. Adaptive single-wave Tier-2 staging capacity selector (`NDB-1`/`NDB-2`) UMA conservation,
;;;   4. Universal pure-Scheme 0-ULP PLE host dequantizers (`Q4_1`, `Q5_0`, `Q4_0`, `Q8_0`, `F32`, `IQ4_NL`),
;;;   5. Direct ICS `+temporal-scope-residency` downward dispatch into Epistemic-Collapse turns (`NDB-4`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/profiles/inference/model-spec-contracts
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/profiles/inference/objects
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/host-uma-weight-profile
        :tao3k/kontinuum/std/lease/host-uma-process-lease
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-reduce-and-mtp-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-grouped-tiles
        :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
        :tao3k/kontinuum/runtime/wavefront/ple-host-gather
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/runtime/residency/epistemic-temporal-scope-expert-bridge)

(export qwen4-split-moe-and-nodecode-staging-pbt-test)

(def qwen4-split-moe-and-nodecode-staging-pbt-test
  (test-suite "Qwen4-35B-A3B-Uncensored split-MoE, PLE multi-quant, and Epistemic-Collapse staging PBT"

    (test-case "Dynamic Qwen4MoeUncensoredModelProfile resolves cleanly via POO catalog"
      (check (object? Qwen4MoeUncensoredModelProfile.) => #t)
      (check (qwen4-moe-profile-valid? Qwen4MoeUncensoredModelProfile.) => #t)
      (check (.@ Qwen4MoeUncensoredModelProfile. profile-id) => 'qwen4-35b-a3b-moe-uncensored)
      (check (.@ Qwen4MoeUncensoredModelProfile. weight-dtype) => 'q4_k)
      (check (model-spec-weight-dtype-valid? 'iq4_xs) => #t)
      (check (model-spec-weight-dtype-valid? 'q5_k) => #t)
      (check (model-spec-weight-dtype-valid? 'q6_k) => #t)
      (check (model-profile-checkpoint-dir Qwen4MoeUncensoredModelProfile.)
             => "Qwen4-35B-A3B-Uncensored-GGUF")
      (check (model-profile-checkpoint-file Qwen4MoeUncensoredModelProfile.)
             => "Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf")
      (check (eq? (resolve-model-profile 'qwen4-35b-a3b-moe-uncensored)
                  Qwen4MoeUncensoredModelProfile.) => #t)
      (check (eq? (resolve-model-profile 'qwen4-moe-uncensored)
                  Qwen4MoeUncensoredModelProfile.) => #t)
      (check (eq? (resolve-model-profile 'qwen4-35b-a3b-uncensored)
                  Qwen4MoeUncensoredModelProfile.) => #t)
      (check (model-profile-catalog-unique-keys?) => #t))

    (test-case "Split Gate+Up and Down multi-quant dtype admissibility covers AD-IQ4_XS and AD-Q4_K_M"
      (for-each (lambda (gt) (check (split-gu-dtype-supported? gt) => #t))
                (list +split-ggml-q4-0+ +split-ggml-q8-0+ +split-ggml-q4-k+
                      +split-ggml-q5-k+ +split-ggml-iq4-xs+))
      (check (split-gu-dtype-supported? 99) => #f)
      (for-each (lambda (gt) (check (split-dn-dtype-supported? gt) => #t))
                (list +split-ggml-q4-0+ +split-ggml-q5-0+ +split-ggml-q8-0+
                      +split-ggml-q4-k+ +split-ggml-q5-k+ +split-ggml-q6-k+))
      (check (split-dn-dtype-supported? 99) => #f))

    (test-case "NDB-1/NDB-2 adaptive Tier-2 stageCap conserves UMA budget and collapses multi-waves"
      (let* ((sbyte 1703936)
             (dkv   3541)
             (bud   6400)
             (nl    41)
             (cap   32)
             (sc    (pre-wired-select-adaptive-stage-cap dkv bud nl cap sbyte min-sc: 16))
             (t1-m  (pre-wired-pool-ceil-mib (* nl cap sbyte)))
             (st-m  (pre-wired-pool-ceil-mib (* sc sbyte))))
        (check sc => 48)
        (check (<= (+ dkv t1-m st-m) bud) => #t)
        (check (<= st-m 128) => #t))
      (let* ((sbyte 4120576)
             (dkv   2200)
             (bud   6400)
             (nl    30)
             (cap   26)
             (sc    (pre-wired-select-adaptive-stage-cap dkv bud nl cap sbyte min-sc: 16))
             (t1-m  (pre-wired-pool-ceil-mib (* nl cap sbyte)))
             (st-m  (pre-wired-pool-ceil-mib (* sc sbyte))))
        (check sc => 32)
        (check (<= (+ dkv t1-m st-m) bud) => #t)
        (check (<= st-m 128) => #t))
      (let* ((sbyte 4120576)
             (dkv   2200)
             (bud   5300)
             (nl    30)
             (cap   26)
             (sc    (pre-wired-select-adaptive-stage-cap dkv bud nl cap sbyte min-sc: 16)))
        (check sc => 16)))

    (test-case "Pure-Scheme IEEE-754 F16/BF16/F32 helpers used by Q4_1/Q5_0/Q4_0/Q8_0 PLE dequant"
      (check (fl= (f16-u16->f32 #x3C00) 1.0) => #t)
      (check (fl= (f16-u16->f32 #xC000) -2.0) => #t)
      (check (fl= (bf16-u16->f32 #x3F80) 1.0) => #t)
      (check (f32->u32-bits 1.0) => #x3F800000)
      (check (f32->u32-bits -2.0) => #xC0000000))

    (test-case "NDB-4 ICS Epistemic-Collapse dispatch/commit safely no-ops when scheduler unattached"
      (check (epistemic-temporal-scope-dispatch-nodecode-turn!
               #f #f #f "research-lab" 10 10 0 1) => #f)
      (check (epistemic-temporal-scope-commit-nodecode-turn! #f #f #f) => 0))

    (test-case "NDB-5 Oversized 21.07 GiB verified pre-wired sparse MoE admitted while dense/packed rejected"
      (let* ((tel  (make-host-memory-telemetry
                     32768 12000 12000 3275 3056 4818 9000 14336 12691 0 77 21845 0 0 0 0 12 8 4 #t))
             (p-sp (host-uma-compute-weight-profile
                     HostUmaWeightResidencyEstimator. 21576 390 #t #t 256 8 "qwen4exp"))
             (p-dn (host-uma-compute-weight-profile
                     HostUmaWeightResidencyEstimator. 21576 390 #t #t 0 0 "qwen4dense"))
             (p-pk (host-uma-compute-weight-profile
                     HostUmaWeightResidencyEstimator. 21576 390 #t #f 256 8 "qwen4exp"))
             (v-sp (host-uma-classify-admission-with-profile
                     HostUmaCrossProcessGuard. tel '() 'primary p-sp #t 0.0))
             (v-dn (host-uma-classify-admission-with-profile
                     HostUmaCrossProcessGuard. tel '() 'primary p-dn #t 0.0))
             (v-pk (host-uma-classify-admission-with-profile
                     HostUmaCrossProcessGuard. tel '() 'primary p-pk #t 0.0)))
        (check (host-uma-weight-profile-verified-sparse-moe? p-sp) => #t)
        (check (host-uma-weight-profile-active-working-set-mib p-sp) => 5784)
        (check (host-uma-admission-verdict-action v-sp) => 'admit-now)
        (check (host-uma-admission-verdict-reason v-dn) => 'reject-model-exceeds-host-uma-cap)
        (check (host-uma-admission-verdict-reason v-pk) => 'reject-model-exceeds-host-uma-cap)))

    (test-case "MGS-1: pre-wired-ndb1-min-stage-cap keeps Q4_K_M staging <= 128 MiB"
      (let* ((sc-q4km (pre-wired-ndb1-min-stage-cap 4341760))
             (sc-qwen (pre-wired-ndb1-min-stage-cap 1441792))
             (sc-huge (pre-wired-ndb1-min-stage-cap 16777216)))
        (check (and (fx>= sc-q4km 16) (fx<= sc-q4km 33)) => #t)
        (check (<= (* sc-q4km 4341760) (* 128 1048576)) => #t)
        (check sc-qwen => 48)
        (check sc-huge => 16)))

    (test-case "MGS-2/3/4: Split grouped, Q8_0 MTP, and superblock indirect Down AST kernels emit cleanly"
      (let* ((grp-ast (emit-per-expert-sliced-moe-split-grouped-tiles-ast))
             (grp-nms (map cadr grp-ast))
             (mtp-ast (emit-base-reduce-and-mtp-ops-ast))
             (mtp-nms (map cadr mtp-ast)))
        (check (length grp-ast) => 12)
        (check (and (memq 'mg_moe_gu_split_4slice_grouped_iq4xs grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_gu_split_4slice_grouped_q4_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_gu_split_4slice_grouped_q5_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_gu_split_4slice_grouped_q8_0 grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_8slice_grouped_q4_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_8slice_grouped_q5_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_8slice_grouped_q6_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_ind_q4_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_ind_q5_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_ind_q6_k grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_ind_iq4xs grp-nms) #t) => #t)
        (check (and (memq 'mg_moe_gu_split_q8_0 mtp-nms) #t) => #t)
        (check (and (memq 'mg_moe_down_q8_0 mtp-nms) #t) => #t)))

    (test-case "MGS-6: UMA-adaptive MTP compile admission & residency ROI guard prevent tight-UMA starvation"
      (check (mtp-uma-compile-admissible? #f #f 8192) => #t)
      (check (mtp-uma-compile-admissible? #t #f 3072) => #f)
      (check (mtp-uma-compile-admissible? #t #t 3072) => #t)
      (check (mtp-uma-compile-admissible? #t #f 4096) => #t)
      (check (mtp-uma-compile-admissible? #t #f 14336) => #t)
      (check (epistemic-session-mtp-roi-admissible? #f) => #t))))
