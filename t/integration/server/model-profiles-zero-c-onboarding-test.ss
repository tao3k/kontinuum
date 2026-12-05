;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 12 Integration Suite: Zero-C-Edit Multi-Model Open-Source Profile
;;; Showcase (`Qwen4-35B-A3B`, `DeepSeek-V3`, `Llama-4-Scout`, `Gemma-4`).

(import :std/test
        (only-in :clan/poo/object .get .@ .call .o)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-model-props
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/models/profile/binding-core
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/inference/qwen4-moe
        :tao3k/kontinuum/profiles/inference/deepseek-v3
        :tao3k/kontinuum/profiles/inference/llama4-moe
        :tao3k/kontinuum/profiles/inference/gemma4)

(export model-profiles-zero-c-onboarding-test)

(def (%run-decode-trace eng arena bctx steps start-tok)
  (let ((seq (c-kont-seq-create arena 8)))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok) (acc '()))
          (if (fx>= pos steps)
            (reverse acc)
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (let ((ran (c-kont-engine-batch-exec eng bctx 1 1)))
                (unless (fx= ran 1)
                  (error "Unexpected engine-batch-exec result" ran pos))
                (let ((next-tok (c-kont-batch-result-token bctx 0))
                      (lhash    (c-kont-engine-batch-logits-fnv64 eng 0)))
                  (lp (fx+ pos 1) next-tok (cons (cons next-tok lhash) acc))))))))
      (lambda ()
        (c-kont-seq-release-all seq)))))

(def (%verify-live-plan-0ulp! backend-str model plan-backend plan-fn prof gen start-tok)
  (let* ((nl    (c-kont-model-n-layers model))
         (plan  (plan-fn prof nl plan-backend #t 'mixed gen))
         (arena (c-kont-arena-create 32 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend-str model arena 4 32))
         (bctx  (c-kont-batch-ctx-create model 4 32)))
    (dynamic-wind
      void
      (lambda ()
        (check (verify-plan-liveness-and-custody (compiled-plan-ops plan) nl #t) => 'ok)
        (let* ((base-trace (%run-decode-trace eng arena bctx 3 start-tok))
               (words      (compiled-plan-u32-words plan))
               (op-cnt     (compiled-plan-op-count plan))
               (saved      (compiled-plan-fused-saved-ops plan))
               (dig        (compiled-plan-digest plan)))
          ;; Forged digest MUST fail closed on C11 engine!
          (check (c-kont-engine-install-plan-bytecode-u32
                   eng 2 1 words op-cnt nl gen saved (bitwise-xor dig 1))
                 => 0)
          ;; Authentic Plan Bytecode installs cleanly and executes with 0-ULP parity!
          (check (c-kont-engine-install-plan-bytecode-u32
                   eng 2 1 words op-cnt nl gen saved dig)
                 => 1)
          (check (c-kont-engine-active-plan-scheme-owned eng) => 1)
          (check (c-kont-engine-active-plan-op-count eng) => op-cnt)
          (check (= (c-kont-engine-active-plan-digest eng) dig) => #t)
          (let ((plan-trace (%run-decode-trace eng arena bctx 3 start-tok)))
            (check (length plan-trace) => 3)
            (for-each
              (lambda (b p)
                (check (car p) => (car b))
                (check (= (cdr p) (cdr b)) => #t))
              base-trace plan-trace))))
      (lambda ()
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def model-profiles-zero-c-onboarding-test
  (test-suite "Phase 12: Zero-C-Edit Multi-Model Open-Source Profile Showcase"
    (test-case "1. Resolve Qwen4-MoE, DeepSeek-V3, Llama-4-Scout & Gemma-4 (26B-A4B + 31B) via Profiles.inference"
      (let* ((mod       (.get Profiles inference))
             (list-fn   (.get mod list-model-profiles))
             (resolve   (.get mod resolve-model-profile))
             (catalog   (.get mod ModelProfileCatalog))
             (hw-base   (.get mod HardwareProfile.))
             (kd-base   (.get mod KernelDispatchProfile.))
             (srv-base  (.get mod ServingProfile.))
             (compose-b (.get mod compose-bundle))
             (valid-b   (.get mod validate-bundle))
             (lower-b   (.get mod lower-bundle))
             (ids       (list-fn))
             (q4        (resolve 'qwen4-moe))
             (ds        (resolve 'deepseek-v3))
             (l4        (resolve 'llama4-moe))
             (g4m       (resolve 'gemma4-moe))
             (g4d       (resolve 'gemma4-dense))
             (variants  (list (resolve 'deepseek-v3-671b-mla-moe-q4)
                              (resolve 'deepseek-v3-671b-mla-moe-mxfp4)
                              (resolve 'llama4-scout-17b-16e-f16)
                              (resolve 'llama4-scout-17b-16e-mxfp4)
                              (resolve 'gemma4-26b-a4b-moe-mxfp4)
                              (resolve 'gemma4-26b-a4b-moe-ptq1)
                              (resolve 'gemma4-31b-dense-mxfp4)))
             (floor-p   (.o require-poo-contract?: #t
                            require-audit-0ulp?: #t
                            require-formal-proof?: #f)))
        ;; Catalog lists all 4 open-source families + quantization variants; unknown -> #f.
        (for-each
          (lambda (pid) (check (not (not (memq pid ids))) => #t))
          '(qwen4-35b-a3b-moe deepseek-v3-671b-mla-moe llama4-scout-17b-16e
            gemma4-26b-a4b-moe gemma4-26b-a4b-moe-ptq1 gemma4-31b-dense))
        (check (resolve 'unknown-nonexistent-model) => #f)
        (check (eq? (resolve 'deepseek-v3-671b-mla-moe) ds) => #t)
        (check (eq? (resolve 'llama4-scout-17b-16e) l4) => #t)
        (check (eq? (resolve 'gemma4) g4m) => #t)
        (check (eq? (resolve 'gemma4-31b-dense) g4d) => #t)
        (check (eq? (.get catalog deepseek-v3-671b-mla-moe) ds) => #t)
        (check (eq? (.get catalog llama4-scout-17b-16e) l4) => #t)
        (check (eq? (.get catalog gemma4-26b-a4b-moe) g4m) => #t)
        (check (eq? (.get catalog gemma4-31b-dense) g4d) => #t)

        ;; Validate & lower all base profiles and 2-line quantization variants.
        (for-each
          (lambda (p)
            (check (eq? (.call p .validate) p) => #t)
            (check (model-profile-desc? (.call p .lower)) => #t))
          (append (list q4 ds l4 g4m g4d) variants))
        (check (.@ ds n-layers) => 61)
        (check (.@ ds n-routed-experts) => 256)
        (check (.@ l4 n-layers) => 48)
        (check (.@ l4 n-routed-experts) => 16)
        (check (.@ g4m n-layers) => 30)
        (check (.@ g4m n-routed-experts) => 128)
        (check (.@ g4m sliding-window) => 1024)
        (check (.@ g4m attention-k-eq-v?) => #t)
        (check (.@ g4d n-layers) => 60)
        (check (.@ g4d ffn-dim) => 21504)
        (check (.@ (resolve 'gemma4-26b-a4b-moe-ptq1) weight-dtype) => 'ptq1_0)
        (check (model-profile-desc-state-kind (deepseek-v3-profile-lowered)) => 1)
        (check (model-profile-desc-state-kind (llama4-moe-profile-lowered)) => 0)
        (check (model-profile-desc-n-layers (gemma4-profile-lowered Gemma4Dense31BModelProfile.)) => 60)

        ;; ProfileBundle. composition & Band-5 lowering for all 4 families (5 canonical profiles).
        (for-each
          (lambda (mp)
            (let* ((b  (compose-b mp hw-base kd-base srv-base floor-p))
                   (cp (lower-b b)))
              (check (valid-b b) => 'ok)
              (check (compiled-runtime-profile-require-audit-0ulp? cp) => #t)
              (check (> (compiled-runtime-profile-bundle-digest cp) 0) => #t)))
          (list q4 ds l4 g4m g4d))

        ;; SpeculationProfile. validation & lowering across all 4 families.
        (let ((q4-spec (.get mod Qwen4MoeSpecProfile.)))
          (check (eq? (.call q4-spec .validate) q4-spec) => #t))
        (for-each
          (lambda (sp) (check (eq? (.call sp .validate) sp) => #t))
          (list Qwen4MoeSpecProfile. DeepSeekV3SpecProfile.
                Llama4MoeSpecProfile. Gemma4SpecProfile.))
        (check (spec-policy-desc-max-w (qwen4-moe-spec-profile-lowered)) => 6)
        (check (spec-policy-desc-max-w (deepseek-v3-spec-profile-lowered)) => 4)
        (check (spec-policy-desc-max-w (llama4-moe-spec-profile-lowered)) => 6)
        (check (spec-policy-desc-max-w (gemma4-spec-profile-lowered)) => 6)))

    (test-case "2. Compile & install WBT for all 4 families (5 topologies) with FNV-64 parity & forged rejection"
      (dynamic-wind
        void
        (lambda ()
          (c-kont-weight-binding-reset)
          (let* ((wbt-q4  (qwen4-moe-weight-binding-table Qwen4MoeModelProfile. 1))
                 (wbt-ds  (deepseek-v3-weight-binding-table DeepSeekV3ModelProfile. 2))
                 (wbt-l4  (llama4-moe-weight-binding-table Llama4MoeModelProfile. 3))
                 (wbt-g4m (gemma4-weight-binding-table Gemma4Moe26BModelProfile. 4))
                 (wbt-g4d (gemma4-weight-binding-table Gemma4Dense31BModelProfile. 5))
                 (d-q4    (compiled-weight-binding-table-digest-fnv64 wbt-q4))
                 (d-ds    (compiled-weight-binding-table-digest-fnv64 wbt-ds))
                 (d-l4    (compiled-weight-binding-table-digest-fnv64 wbt-l4))
                 (d-g4d   (compiled-weight-binding-table-digest-fnv64 wbt-g4d)))
            (check (not (= d-q4 d-ds)) => #t)
            (check (not (= d-ds d-l4)) => #t)
            (check (not (= d-l4 d-g4d)) => #t)
            (for-each
              (lambda (tbl)
                (let* ((ents (compiled-weight-binding-table-entries tbl))
                       (buf  (pack-weight-binding-entries-u8 ents))
                       (dig  (compiled-weight-binding-table-digest-fnv64 tbl))
                       (mf   (compiled-weight-binding-table-meta-flags tbl))
                       (gen  (compiled-weight-binding-table-generation tbl))
                       (cnt  (length ents))
                       (prev-gen (c-kont-weight-binding-active-generation)))
                  (check (validate-compiled-weight-binding-table tbl) => '())
                  (check (fx> cnt 0) => #t)
                  (check (fx<= cnt +wbt-max-entries+) => #t)
                  (check (c-kont-weight-binding-install-u8
                           buf (u8vector-length buf) cnt mf gen (bitwise-xor dig 1))
                         => 0)
                  (check (c-kont-weight-binding-active-generation) => prev-gen)
                  (check (c-kont-weight-binding-install-u8
                           buf (u8vector-length buf) cnt mf gen dig)
                         => 1)
                  (check (c-kont-weight-binding-active-digest) => dig)
                  (check (c-kont-weight-binding-active-entry-count) => cnt)
                  (check (c-kont-weight-binding-active-generation) => gen)
                  (check (c-kont-weight-binding-active-meta-flags) => mf)))
              (list wbt-q4 wbt-ds wbt-l4 wbt-g4m wbt-g4d))
            (c-kont-weight-binding-reset)
            (check (c-kont-weight-binding-active-generation) => 0)))
        (lambda ()
          (c-kont-weight-binding-reset))))

    (test-case "3. DeepSeek-V3, Llama-4-Scout & Gemma-4 (MoE + Dense) Plan Bytecode -> Live CPU & Metal 0-ULP"
      ;; Full-depth canonical Plan Bytecode compilation across all new model profiles.
      (let ((p-ds61 (deepseek-v3-plan-program DeepSeekV3ModelProfile. 61 'apple-metal #t 'mixed 1))
            (p-l448 (llama4-moe-plan-program Llama4MoeModelProfile. 48 'apple-metal #t 'mixed 1))
            (p-g4m  (gemma4-plan-program Gemma4Moe26BModelProfile. 30 'apple-metal #t 'mixed 1))
            (p-g4d  (gemma4-plan-program Gemma4Dense31BModelProfile. 60 'apple-metal #t 'mixed 1)))
        (check (verify-plan-liveness-and-custody (compiled-plan-ops p-ds61) 61 #t) => 'ok)
        (check (compiled-plan-arch-kind p-ds61) => 'mla-moe)
        (check (verify-plan-liveness-and-custody (compiled-plan-ops p-l448) 48 #t) => 'ok)
        (check (compiled-plan-arch-kind p-l448) => 'gqa-moe)
        (check (verify-plan-liveness-and-custody (compiled-plan-ops p-g4m) 30 #t) => 'ok)
        (check (compiled-plan-arch-kind p-g4m) => 'gqa-moe)
        (check (verify-plan-liveness-and-custody (compiled-plan-ops p-g4d) 60 #t) => 'ok)
        (check (compiled-plan-arch-kind p-g4d) => 'gqa-qknorm))

      ;; Live 2L MLA+MoE (DeepSeek-V3), 2L GQA+MoE (Llama-4-Scout & Gemma-4-26B-A4B), 2L Dense (Gemma-4-31B)
      (let ((m-ds  (c-kont-model-create-mla-moe 2 128 4 48 32 16 8 2 96 64 128 8 4242))
            (m-l4  (c-kont-model-create-gqa-moe 2 128 4 2 1 8 2 96 64 128 8 4243))
            (m-g4d (c-kont-model-create 2 128 4 2 256 64 8 4244)))
        (dynamic-wind
          void
          (lambda ()
            (check (c-kont-model-set-moe-routing-kind m-ds 1) => 0)
            (%verify-live-plan-0ulp! "cpu" m-ds  'cpu-c11 deepseek-v3-plan-program DeepSeekV3ModelProfile. 1 7)
            (%verify-live-plan-0ulp! "cpu" m-l4  'cpu-c11 llama4-moe-plan-program  Llama4MoeModelProfile. 1 11)
            (%verify-live-plan-0ulp! "cpu" m-l4  'cpu-c11 gemma4-plan-program      Gemma4Moe26BModelProfile. 2 11)
            (%verify-live-plan-0ulp! "cpu" m-g4d 'cpu-c11 gemma4-plan-program      Gemma4Dense31BModelProfile. 1 13)
            (when (fx= (c-kont-backend-available "metal") 1)
              (%verify-live-plan-0ulp! "metal" m-ds  'apple-metal deepseek-v3-plan-program DeepSeekV3ModelProfile. 3 7)
              (%verify-live-plan-0ulp! "metal" m-l4  'apple-metal llama4-moe-plan-program  Llama4MoeModelProfile. 3 11)
              (%verify-live-plan-0ulp! "metal" m-l4  'apple-metal gemma4-plan-program      Gemma4Moe26BModelProfile. 4 11)
              (%verify-live-plan-0ulp! "metal" m-g4d 'apple-metal gemma4-plan-program      Gemma4Dense31BModelProfile. 2 13)))
          (lambda ()
            (when m-ds  (c-kont-model-destroy m-ds))
            (when m-l4  (c-kont-model-destroy m-l4))
            (when m-g4d (c-kont-model-destroy m-g4d))))))))
