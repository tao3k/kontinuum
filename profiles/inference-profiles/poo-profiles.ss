;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open Gerbil-POO C4 Self-Tuning Profile Object System
;;; (`profiles/inference-profiles/poo-profiles.ss`):
;;;
;;;   Lifts every Model, Hardware, Kernel-Dispatch, Serving, and Bundle Profile
;;;   into open `:clan/poo/object` C4 prototypes so automated optimizers, agents,
;;;   and operators can dynamically introspect schemas, derive immutable patched
;;;   prototypes (`poo-derive-profile` via `.mix` + `object<-alist`), diff two
;;;   prototypes, inspect C4 provenance & resource budgets (`poo-explain-profile`),
;;;   validate fail-closed under the Band-5 monotonic governance floor, and lower
;;;   directly into the zero-POO AOT `compiled-runtime-profile` (`runtime-core.ss`).

(import (only-in :clan/poo/object .def .o .@ .get .ref .mix .all-slots .alist object<-alist)
        "runtime-core.ss")

(export ModelProfile.
        Qwen35Hybrid27BProfile.
        Qwen25Dense3BProfile.
        DeepSeekMlaMoeProfile.
        LlamaDenseGqaProfile.
        HardwareProfile.
        AppleM2Pro32GProfile.
        AppleM4Max128GProfile.
        CudaRtx4090Profile.
        CudaH100Profile.
        PortableCpu32GProfile.
        KernelDispatchProfile.
        AppleM2ProQ2tDispatchProfile.
        CudaSm89Q2tDispatchProfile.
        PortableCpuDispatchProfile.
        ServingProfile.
        Audit0UlpServingProfile.
        FastCommodityServingProfile.
        ProfileBundle.
        poo-profile-schema
        poo-derive-profile
        poo-diff-profiles
        poo-compose-profile-bundle
        poo-lower-profile-bundle
        poo-validate-profile-bundle
        poo-explain-profile
        poo-select-kernel-rule
        poo-apply-tuning-patch)

;;; =========================================================================
;;; 1. Open POO C4 Model Profile Prototypes (Extensible Without C Edits)
;;; =========================================================================

(.def ModelProfile.
  axis: 'model
  profile-id: 'gqa-base
  family: 'gqa-dense
  state-kind: 0
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 294912
  n-layers: 32
  weight-dtype: 'q4_0
  prefix-publish-policy: 'block-aligned
  tier3-cartridge-mode: 'kslab-only
  default-spec-window: 4
  default-prefill-chunk: 512
  weight-roles: '(embed lm-head norm-att attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down))

(.def (Qwen35Hybrid27BProfile. @ ModelProfile.)
  profile-id: 'qwen35-27b-ptq1
  family: 'hybrid-ssm
  state-kind: 2
  decoupled-ssm?: #t
  ssm-slot-bytes: 44826624
  kv-block-bytes: 2228224
  n-layers: 64
  weight-dtype: 'ptq1_0
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-plus-kssm
  weight-roles: '(embed lm-head norm-att ssm-qkv ssm-z ssm-conv1d ssm-a-log ssm-dt-bias ssm-out
                  attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down))

(.def (Qwen25Dense3BProfile. @ ModelProfile.)
  profile-id: 'qwen25-3b-gqa
  n-layers: 36)

(.def (DeepSeekMlaMoeProfile. @ ModelProfile.)
  profile-id: 'deepseek-mla-moe
  family: 'mla-moe
  state-kind: 1
  kv-block-bytes: 524288
  n-layers: 61
  weight-dtype: 'fp8_e4m3
  weight-roles: '(embed lm-head norm-att mla-kv-a mla-kv-b mla-q-a mla-q-b attn-o moe-router moe-experts))

(.def (LlamaDenseGqaProfile. @ ModelProfile.)
  profile-id: 'llama-gqa
  kv-block-bytes: 524288
  n-layers: 32)

;;; =========================================================================
;;; 2. Open POO C4 Hardware & Silicon Target Prototypes
;;; =========================================================================

(.def HardwareProfile.
  axis: 'hardware
  profile-id: 'portable-cpu-32gb
  backend: 'portable-cpu
  silicon-target: 'cpu-simd
  max-sram-bytes: 32768
  ram-mib: 32768
  ssm-pool-mib: 4096
  ssm-ring-max-mib: 512
  tier3-disk-mib: 8192
  smp-workers: 8)

(.def (AppleM2Pro32GProfile. @ HardwareProfile.)
  profile-id: 'apple8-m2pro-32gb
  backend: 'apple-metal
  silicon-target: 'apple8-m2pro)

(.def (AppleM4Max128GProfile. @ HardwareProfile.)
  profile-id: 'apple9-m4max-128gb
  backend: 'apple-metal
  silicon-target: 'apple9-m3m4
  ram-mib: 131072
  ssm-pool-mib: 16384
  ssm-ring-max-mib: 2048
  tier3-disk-mib: 32768
  smp-workers: 12)

(.def (CudaRtx4090Profile. @ HardwareProfile.)
  profile-id: 'cuda-sm89-rtx4090-24gb
  backend: 'cuda
  silicon-target: 'cuda-sm89
  max-sram-bytes: 49152
  ram-mib: 24576
  ssm-pool-mib: 3072
  tier3-disk-mib: 16384)

(.def (CudaH100Profile. @ HardwareProfile.)
  profile-id: 'cuda-sm90-h100-80gb
  backend: 'cuda
  silicon-target: 'cuda-sm90
  max-sram-bytes: 49152
  ram-mib: 81920
  ssm-pool-mib: 16384
  ssm-ring-max-mib: 2048
  tier3-disk-mib: 65536
  smp-workers: 16)

(.def (PortableCpu32GProfile. @ HardwareProfile.)
  profile-id: 'portable-cpu-32gb)

;;; =========================================================================
;;; 3. Open POO C4 Kernel Dispatch Policy Prototypes
;;; =========================================================================

(.def KernelDispatchProfile.
  axis: 'kernel-dispatch
  profile-id: 'portable-cpu-dispatch
  silicon-target: 'cpu-simd
  dispatch-rules: +portable-cpu-rules+)

(.def (AppleM2ProQ2tDispatchProfile. @ KernelDispatchProfile.)
  profile-id: 'apple8-m2pro-q2t-dispatch
  silicon-target: 'apple8-m2pro
  dispatch-rules: +apple8-m2pro-q2t-rules+)

(.def (CudaSm89Q2tDispatchProfile. @ KernelDispatchProfile.)
  profile-id: 'cuda-sm89-q2t-dispatch
  silicon-target: 'cuda-sm89
  dispatch-rules: +cuda-sm89-q2t-rules+)

(.def (PortableCpuDispatchProfile. @ KernelDispatchProfile.)
  profile-id: 'portable-cpu-dispatch)

;;; =========================================================================
;;; 4. Open POO C4 Serving & Composable Bundle Prototypes
;;; =========================================================================

(.def ServingProfile.
  axis: 'serving
  profile-id: 'serving-audit-0ulp
  weight-mem-mode: 'mmap-q2t
  kv-dtype: 'q8_0
  ssm-state-dtype: 'f32
  spec-window: 4
  prefill-chunk-tokens: 512
  tier3-enabled?: #t
  ssm-ring-max-mib: 512
  reserved-active-ssm-slots: 4
  require-poo-contract?: #t
  require-audit-0ulp?: #t
  require-formal-proof?: #f)

(.def (Audit0UlpServingProfile. @ ServingProfile.)
  profile-id: 'serving-audit-0ulp
  ssm-state-dtype: 'f32
  require-audit-0ulp?: #t)

(.def (FastCommodityServingProfile. @ ServingProfile.)
  profile-id: 'serving-fast-commodity
  ssm-state-dtype: 'q8_0
  require-audit-0ulp?: #f)

(.def ProfileBundle.
  axis: 'bundle
  model-profile: Qwen35Hybrid27BProfile.
  hardware-profile: AppleM2Pro32GProfile.
  kernel-profile: AppleM2ProQ2tDispatchProfile.
  serving-profile: Audit0UlpServingProfile.
  governance-floor: (.o require-poo-contract?: #t
                        require-audit-0ulp?: #f
                        require-formal-proof?: #f)
  actual-ssm-pool-slots: -1
  generation: 1)

;;; =========================================================================
;;; 5. Machine-Introspectable & Agent-Self-Tuning POO Protocol
;;; =========================================================================

;;; 1. Introspect tunable schema (optionally filtered by axis symbol).
(def (poo-profile-schema (axis-opt #f)) => :list
  (if (not axis-opt)
    +runtime-profile-slot-schema+
    (let lp ((rest +runtime-profile-slot-schema+) (acc '()))
      (cond
        ((null? rest) (reverse acc))
        ((eq? (profile-slot-meta-axis (car rest)) axis-opt)
         (lp (cdr rest) (cons (car rest) acc)))
        (else (lp (cdr rest) acc))))))

;;; 2. Dynamically derive a brand-new immutable POO prototype from a machine/agent
;;;    patch alist via C4 `.mix`, failing closed on unknown slots or out-of-domain values.
(def (poo-derive-profile base-proto (patch-alist : :list)
                         hot-swap-only?: (hot-only? : :boolean := #f))
  (let ((chk (validate-profile-patch-alist patch-alist hot-only?)))
    (unless (eq? chk 'ok)
      (error "POO profile derivation rejected fail-closed" chk))
    (.mix (object<-alist patch-alist) base-proto)))

;;; 3. Compute exact minimal `(slot old-val new-val)` diff across two POO prototypes.
(def (poo-diff-profiles proto-a proto-b) => :list
  (let* ((al-a (.alist proto-a))
         (al-b (.alist proto-b))
         (keys (let lp ((rest (append (map car al-a) (map car al-b))) (seen '()))
                 (cond
                   ((null? rest) (reverse seen))
                   ((memq (car rest) seen) (lp (cdr rest) seen))
                   (else (lp (cdr rest) (cons (car rest) seen)))))))
    (let lp ((ks keys) (diffs '()))
      (if (null? ks)
        (reverse diffs)
        (let* ((k  (car ks))
               (ca (assq k al-a))
               (cb (assq k al-b))
               (va (if ca (cdr ca) '<unbound>))
               (vb (if cb (cdr cb) '<unbound>)))
          (if (equal? va vb)
            (lp (cdr ks) diffs)
            (lp (cdr ks) (cons (list k va vb) diffs))))))))

;;; 4. Compose orthogonal POO prototypes under a Band-5 monotonic governance floor.
(def (poo-compose-profile-bundle model-p hw-p kernel-p serving-p
                                 governance-floor: (floor-p (.o require-poo-contract?: #t
                                                                require-audit-0ulp?: #f
                                                                require-formal-proof?: #f))
                                 actual-ssm-pool-slots: (pool-slots : :fixnum := -1)
                                 generation: (gen : :fixnum := 1))
  (.mix (object<-alist
          (list (cons 'model-profile model-p)
                (cons 'hardware-profile hw-p)
                (cons 'kernel-profile kernel-p)
                (cons 'serving-profile serving-p)
                (cons 'governance-floor floor-p)
                (cons 'actual-ssm-pool-slots pool-slots)
                (cons 'generation gen)))
        ProfileBundle.))

(def (poo-slot-or obj (slot : :symbol) default)
  (let ((c (assq slot (.alist obj))))
    (if c (cdr c) default)))

;;; 5. Lower ANY open or machine-derived POO `ProfileBundle.` into the zero-POO
;;;    AOT `compiled-runtime-profile` (ready for `kontinuum-serve` & C11 ABI).
(def (poo-lower-profile-bundle bundle) => compiled-runtime-profile
  (let* ((mp (poo-slot-or bundle 'model-profile Qwen35Hybrid27BProfile.))
         (hp (poo-slot-or bundle 'hardware-profile AppleM2Pro32GProfile.))
         (kp (poo-slot-or bundle 'kernel-profile AppleM2ProQ2tDispatchProfile.))
         (sp (poo-slot-or bundle 'serving-profile Audit0UlpServingProfile.))
         (fp (poo-slot-or bundle 'governance-floor (.o require-poo-contract?: #t)))
         (pool-slots (poo-slot-or bundle 'actual-ssm-pool-slots -1))
         (gen        (poo-slot-or bundle 'generation 1))
         (m-desc (make-model-profile-desc
                   (.@ mp profile-id)
                   (.@ mp family)
                   (.@ mp state-kind)
                   (.@ mp decoupled-ssm?)
                   (.@ mp ssm-slot-bytes)
                   (.@ mp kv-block-bytes)
                   (.@ mp n-layers)
                   (.@ mp weight-dtype)
                   (.@ mp prefix-publish-policy)
                   (.@ mp tier3-cartridge-mode)
                   (.@ mp default-spec-window)
                   (.@ mp default-prefill-chunk)
                   (.@ mp weight-roles)))
         (h-desc (make-hardware-profile-desc
                   (.@ hp profile-id)
                   (.@ hp backend)
                   (.@ hp silicon-target)
                   (.@ hp max-sram-bytes)
                   (.@ hp ram-mib)
                   (.@ hp ssm-pool-mib)
                   (.@ hp ssm-ring-max-mib)
                   (.@ hp tier3-disk-mib)
                   (.@ hp smp-workers)))
         (s-desc (make-serving-profile-desc
                   (.@ sp profile-id)
                   (.@ sp weight-mem-mode)
                   (.@ sp kv-dtype)
                   (.@ sp ssm-state-dtype)
                   (.@ sp spec-window)
                   (.@ sp prefill-chunk-tokens)
                   (.@ sp tier3-enabled?)
                   (.@ sp ssm-ring-max-mib)
                   (.@ sp reserved-active-ssm-slots)
                   (.@ sp require-poo-contract?)
                   (.@ sp require-audit-0ulp?)
                   (.@ sp require-formal-proof?)))
         (rules  (.@ kp dispatch-rules))
         (f-poo?    (poo-slot-or fp 'require-poo-contract? #t))
         (f-0ulp?   (poo-slot-or fp 'require-audit-0ulp? #f))
         (f-formal? (poo-slot-or fp 'require-formal-proof? #f)))
    (compose-runtime-profile m-desc h-desc rules s-desc
                             f-poo? f-0ulp? f-formal? pool-slots gen)))

;;; 6. Fail-closed validator on any composed POO bundle.
(def (poo-validate-profile-bundle bundle)
  (validate-compiled-runtime-profile (poo-lower-profile-bundle bundle)))

;;; 7. Structured explanation & provenance for agent/operator introspection.
(def (poo-explain-profile bundle) => :list
  (let* ((cp  (poo-lower-profile-bundle bundle))
         (chk (validate-compiled-runtime-profile cp)))
    (using (c cp :- compiled-runtime-profile)
      `((valid? . ,(eq? chk 'ok))
        (validation . ,chk)
        (generation . ,c.generation)
        (bundle-digest . ,c.bundle-digest)
        (provenance . ,c.provenance)
        (budgets . ((max-sram-bytes . ,c.max-sram-bytes)
                    (ssm-slot-bytes . ,c.ssm-slot-bytes)
                    (ssm-ring-max-mib . ,c.ssm-ring-max-mib)
                    (ssm-ring-max-rows . ,c.ssm-ring-max-rows)
                    (ssm-pool-slots . ,c.ssm-pool-slots)
                    (reserved-active-ssm-slots . ,c.reserved-active-ssm-slots)
                    (spine-ssm-slot-cap . ,c.spine-ssm-slot-cap)))
        (assurance . ((require-poo-contract? . ,c.require-poo-contract?)
                      (require-audit-0ulp? . ,c.require-audit-0ulp?)
                      (require-formal-proof? . ,c.require-formal-proof?)))
        (effective-sexpr . ,(compiled-runtime-profile->sexpr cp))))))

;;; 8. Evaluate active kernel dispatch rule for `(op dtype regime B N)` under Band-5 custody.
(def (poo-select-kernel-rule bundle (op : :symbol) (dtype : :symbol)
                             (regime : :symbol) (b : :fixnum) (n : :fixnum))
  => kernel-dispatch-rule
  (let ((cp (poo-lower-profile-bundle bundle)))
    (using (c cp :- compiled-runtime-profile)
      (select-kernel-dispatch-rule
        c.dispatch-rules op dtype regime b n c.max-sram-bytes c.require-audit-0ulp?))))

;;; 9. Atomic one-shot agent self-tuning step:
;;;    Derives a new immutable serving prototype via `.mix`, preserves Band-5
;;;    governance floor, validates fail-closed, increments generation, and
;;;    returns `(values next-bundle compiled-profile)`.
(def (poo-apply-tuning-patch bundle (patch-alist : :list)
                             hot-swap-only?: (hot-only? : :boolean := #t))
  (let* ((old-sp   (poo-slot-or bundle 'serving-profile Audit0UlpServingProfile.))
         (new-sp   (poo-derive-profile old-sp patch-alist hot-swap-only?: hot-only?))
         (next-gen (fx+ (poo-slot-or bundle 'generation 1) 1))
         (next-b   (poo-compose-profile-bundle
                     (poo-slot-or bundle 'model-profile Qwen35Hybrid27BProfile.)
                     (poo-slot-or bundle 'hardware-profile AppleM2Pro32GProfile.)
                     (poo-slot-or bundle 'kernel-profile AppleM2ProQ2tDispatchProfile.)
                     new-sp
                     governance-floor: (poo-slot-or bundle 'governance-floor (.o require-poo-contract?: #t))
                     actual-ssm-pool-slots: (poo-slot-or bundle 'actual-ssm-pool-slots -1)
                     generation: next-gen))
         (cp       (poo-lower-profile-bundle next-b))
         (chk      (validate-compiled-runtime-profile cp)))
    (unless (eq? chk 'ok)
      (error "POO self-tuning patch rejected fail-closed" chk))
    (values next-b cp)))
