;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-lowered AOT Profile Framework Core (`profiles/inference/runtime-core.ss`):
;;;   Pure typed Gerbil records, Band-5 monotonic governance floor, SSM memory
;;;   budget derivation, ordered fail-closed kernel dispatch selection, canonical
;;;   FNV-64 bundle digesting, and machine-introspectable tunable slot schemas.
;;;
;;;   Mirrors `dev/proofs/lean/ProfileDrivenModelKernelFramework.lean` &
;;;   `dev/proofs/quint/profile-driven-model-kernel-framework/` bit-for-bit.
;;;
;;;   Typed AOT compiled module so it links directly into
;;;   AOT Actor-Fanout `kontinuum-serve` via `build.ss --server` AND is wrapped
;;;   by the open C4 self-tuning config system in `configs.ss`.

(import "profile-records.ss")

(export (import: "profile-records.ss")
        +runtime-profile-slot-schema+
        +ref-model-qwen35-27b-ptq1+
        +ref-model-qwen25-3b-gqa+
        +ref-model-deepseek-mla-moe+
        +ref-model-llama-gqa+
        +ref-serving-audit-0ulp+
        +ref-serving-fast-commodity+
        profile-slot-schema-lookup
        profile-slot-value-valid?
        validate-profile-patch-alist
        derive-ssm-ring-max-rows
        derive-spine-ssm-slot-cap
        select-kernel-dispatch-rule
        compute-profile-bundle-digest
        apply-serving-patch-alist
        compose-runtime-profile
        validate-compiled-runtime-profile
        compiled-runtime-profile->sexpr
        pack-runtime-policy-u32
        runtime-policy-digest-fnv64
        unified-profile-bundle-digest-fnv64
        explain-compiled-runtime-profile
        lookup-reference-model-profile
        lookup-reference-hardware-profile
        lookup-reference-kernel-rules)

;;; =========================================================================
;;; 1. Machine-Introspectable Tunable Slot Schema (Self-Tuning Contract)
;;; =========================================================================

(def +core-profile-slot-schema+
  (list
    (make-profile-slot-meta 'weight-mem-mode 'serving 'enum
      '(auto mmap-raw anonymous-q2t mmap-q2t) "mode" 'exclusive #f
      "Weight memory mapping policy (zero-copy mmap vs anonymous Q2T)")
    (make-profile-slot-meta 'kv-dtype 'serving 'enum
      '(auto f32 f16 q8_0) "dtype" 'exclusive #f
      "KV slab storage dtype across HBM/DRAM/Disk tiers")
    (make-profile-slot-meta 'ssm-state-dtype 'serving 'enum
      '(f32 f16 q8_0) "dtype" 'exclusive #f
      "Decoupled GDN SSM recurrent state dtype (forced f32 under Audit0ULP)")
    (make-profile-slot-meta 'spec-window 'serving 'range
      '(0 16) "tokens" 'exclusive #t
      "Speculative verification lookahead window w")
    (make-profile-slot-meta 'prefill-chunk-tokens 'serving 'range
      '(64 16384) "tokens" 'exclusive #t
      "Chunked prefill wave token budget")
    (make-profile-slot-meta 'tier3-enabled? 'serving 'boolean
      '(#f #t) "bool" 'exclusive #t
      "Enable Tier-3 SHA-256 disk cartridge persistence & hydration")
    (make-profile-slot-meta 'ssm-ring-max-mib 'serving 'range
      '(64 8192) "MiB" 'exclusive #t
      "Upper bound on speculative decoupled-SSM ring scratch memory")
    (make-profile-slot-meta 'reserved-active-ssm-slots 'serving 'range
      '(1 256) "slots" 'exclusive #t
      "Reserved SSM pool headroom for active decoding streams vs pinned spines")
    (make-profile-slot-meta 'require-poo-contract? 'assurance 'boolean
      '(#f #t) "bool" 'meet #f
      "Band-5 monotonic governance floor: POO contract validation")
    (make-profile-slot-meta 'require-audit-0ulp? 'assurance 'boolean
      '(#f #t) "bool" 'meet #t
      "Band-5 monotonic governance floor: strict 0-ULP batch invariance")
    (make-profile-slot-meta 'require-formal-proof? 'assurance 'boolean
      '(#f #t) "bool" 'meet #f
      "Band-5 monotonic governance floor: formal proof admission")
    (make-profile-slot-meta 'max-sram-bytes 'hardware 'range
      '(4096 131072) "bytes" 'exclusive #f
      "Target GPU threadgroup/shared SRAM ceiling")
    (make-profile-slot-meta 'ssm-pool-mib 'hardware 'range
      '(0 65536) "MiB" 'exclusive #f
      "Dedicated decoupled-SSM pool memory budget")
    (make-profile-slot-meta 'tier3-disk-mib 'hardware 'range
      '(0 1048576) "MiB" 'exclusive #t
      "Tier-3 disk cartridge LRU capacity budget")
    (make-profile-slot-meta 'host-workers 'hardware 'range
      '(1 64) "threads" 'exclusive #f
      "Actor-Fanout Gambit host worker pool concurrency")))

(def +runtime-profile-slot-schema+
  (append
    +core-profile-slot-schema+
    (map (lambda (spec)
           (apply make-profile-slot-meta spec))
         (append (concurrency-slot-schema-specs)
                 (memory-envelope-slot-schema-specs)))))

(def (profile-slot-schema-lookup (slot-name : :symbol))
  (let lp ((rest +runtime-profile-slot-schema+))
    (cond
      ((null? rest) #f)
      ((eq? (profile-slot-meta-name (car rest)) slot-name) (car rest))
      (else (lp (cdr rest))))))

(def (profile-slot-value-valid? (meta : profile-slot-meta) val) => :boolean
  (using (m meta :- profile-slot-meta)
    (case m.value-type
      ((boolean) (boolean? val))
      ((enum)    (and (symbol? val) (not (not (memq val m.domain)))))
      ((range)   (and (fixnum? val)
                      (pair? m.domain)
                      (pair? (cdr m.domain))
                      (fx>= val (car m.domain))
                      (fx<= val (cadr m.domain))))
      (else #f))))

;;; Returns `'ok` or `(list 'invalid reason detail)`.
(def (validate-profile-patch-alist (patch : :list) (hot-swap-only? : :boolean := #f))
  (let lp ((rest patch) (seen '()))
    (if (null? rest)
      'ok
      (let ((entry (car rest)))
        (if (not (pair? entry))
          (list 'invalid 'malformed-patch-entry "Each patch entry must be (slot . value)")
          (let* ((k (car entry))
                 (v (cdr entry))
                 (m (and (symbol? k) (profile-slot-schema-lookup k))))
            (cond
              ((not m)
               (list 'invalid 'unknown-profile-slot (if (symbol? k) (symbol->string k) "non-symbol")))
              ((memq k seen)
               (list 'invalid 'duplicate-profile-slot (symbol->string k)))
              ((and hot-swap-only? (not (profile-slot-meta-hot-swappable? m)))
               (list 'invalid 'slot-not-hot-swappable (symbol->string k)))
              ((not (profile-slot-value-valid? m v))
               (list 'invalid 'slot-domain-violation (symbol->string k)))
              (else (lp (cdr rest) (cons k seen))))))))))

;;; =========================================================================
;;; 2. Canonical FNV-64 Digest, Budget Derivation & Kernel Dispatch Selection
;;; =========================================================================

;;; Exact mirror of Lean `deriveSsmRingMaxRows`: overflow-free byte floor division.
(def (derive-ssm-ring-max-rows (ring-budget-mib : :fixnum) (ssm-slot-bytes : :fixnum)) => :fixnum
  (if (or (fx<= ring-budget-mib 0) (fx<= ssm-slot-bytes 0))
    0
    (let ((budget-bytes (* ring-budget-mib 1024 1024)))
      (quotient budget-bytes ssm-slot-bytes))))

;;; Exact mirror of Lean `runtime_profile_memory_budget_bounded`: spine cap <= pool - reserved.
(def (derive-spine-ssm-slot-cap (pool-slots : :fixnum) (reserved-active : :fixnum)) => :fixnum
  (if (fx<= pool-slots 0)
    0
    (let ((res (max 0 reserved-active)))
      (if (fx>= res pool-slots) 0 (fx- pool-slots res)))))

(def (rule-matches-request? (r : kernel-dispatch-rule)
                            (op : :symbol) (dtype : :symbol) (regime : :symbol)
                            (b : :fixnum) (n : :fixnum)
                            (max-sram : :fixnum) (require-0ulp? : :boolean))
  => :boolean
  (using (kr r :- kernel-dispatch-rule)
    (and (or (eq? kr.op 'any) (eq? kr.op op))
         (or (eq? kr.dtype 'any) (eq? kr.dtype dtype))
         (or (eq? kr.regime 'any) (eq? kr.regime regime))
         (fx>= b kr.min-b)
         (fx<= b kr.max-b)
         (fx>= n kr.min-n)
         (fx<= n kr.max-n)
         (fx> kr.sram-bytes 0)
         (fx<= kr.sram-bytes max-sram)
         (or (not require-0ulp?) kr.audit-0ulp-ok?))))

;;; Exact mirror of Lean `selectKernelRule` (Theorem 2: fail-closed Audit0ULP & SRAM custody).
(def (select-kernel-dispatch-rule (rules : :list)
                                  (op : :symbol) (dtype : :symbol) (regime : :symbol)
                                  (b : :fixnum) (n : :fixnum)
                                  (max-sram : :fixnum) (require-0ulp? : :boolean))
  => kernel-dispatch-rule
  (let lp ((rest rules))
    (cond
      ((null? rest) +genesis-0ulp-kernel-rule+)
      ((rule-matches-request? (car rest) op dtype regime b n max-sram require-0ulp?)
       (car rest))
      (else (lp (cdr rest))))))

;;; Structural canonical FNV-64 digest strictly independent of model/arch string labels
;;; (mirrors Lean Theorems 1 & 6).
(def (compute-profile-bundle-digest (p : compiled-runtime-profile)) => :integer
  (using (cp p :- compiled-runtime-profile)
    (let* ((h0 +prof-fnv64-offset+)
           (h1 (prof-fnv64-mix-sym h0 cp.backend))
           (h2 (prof-fnv64-mix-sym h1 cp.silicon-target))
           (h3 (prof-fnv64-mix-u32 h2 cp.max-sram-bytes))
           (h4 (prof-fnv64-mix-u32 h3 cp.state-kind))
           (h5 (prof-fnv64-mix-u32 h4 (if cp.decoupled-ssm? 1 0)))
           (h6 (prof-fnv64-mix-u32 h5 cp.ssm-slot-bytes))
           (h7 (prof-fnv64-mix-u32 h6 cp.kv-block-bytes))
           (h8 (prof-fnv64-mix-u32 h7 cp.n-layers))
           (h9 (prof-fnv64-mix-sym h8 cp.weight-dtype))
           (h10 (prof-fnv64-mix-sym h9 cp.weight-mem-mode))
           (h11 (prof-fnv64-mix-sym h10 cp.kv-dtype))
           (h12 (prof-fnv64-mix-sym h11 cp.ssm-state-dtype))
           (h13 (prof-fnv64-mix-sym h12 cp.prefix-publish-policy))
           (h14 (prof-fnv64-mix-sym h13 cp.tier3-cartridge-mode))
           (h15 (prof-fnv64-mix-u32 h14 (if cp.tier3-enabled? 1 0)))
           (h16 (prof-fnv64-mix-u32 h15 cp.spec-window))
           (h17 (prof-fnv64-mix-u32 h16 cp.prefill-chunk-tokens))
           (h18 (prof-fnv64-mix-u32 h17 cp.ssm-ring-max-rows))
           (h19 (prof-fnv64-mix-u32 h18 cp.spine-ssm-slot-cap))
           (h20 (prof-fnv64-mix-u32 h19
                  (bitwise-ior (if cp.require-poo-contract? 1 0)
                               (if cp.require-audit-0ulp? 2 0)
                               (if cp.require-formal-proof? 4 0))))
           (h21 (let lp ((rs cp.dispatch-rules) (acc h20))
                  (if (null? rs)
                    acc
                    (using (kr (car rs) :- kernel-dispatch-rule)
                      (let* ((a1 (prof-fnv64-mix-sym acc kr.op))
                             (a2 (prof-fnv64-mix-sym a1 kr.dtype))
                             (a3 (prof-fnv64-mix-u32 a2 kr.min-b))
                             (a4 (prof-fnv64-mix-u32 a3 kr.max-b))
                             (a5 (prof-fnv64-mix-u32 a4 kr.sram-bytes))
                             (a6 (prof-fnv64-mix-u32 a5 (if kr.audit-0ulp-ok? 1 0)))
                             (a7 (prof-fnv64-mix-u32 a6 kr.kernel-slot-id)))
                        (lp (cdr rs) a7))))))
           (h22 (let lp ((ws cp.weight-roles) (acc h21))
                  (if (null? ws)
                    acc
                    (lp (cdr ws) (prof-fnv64-mix-sym acc (car ws))))))
           (h23 (mix-concurrency-profile-fnv64 h22 cp.concurrency-policy))
           (h24 (mix-memory-envelope-fnv64 h23 cp.memory-envelope)))
      (if (= h24 0) 1 h24))))

;;; =========================================================================
;;; 3. Composition, Band-5 Monotonic Governance Floor & Validation
;;; =========================================================================

(def (apply-serving-patch-alist (base : serving-profile-desc) (patch : :list))
  => serving-profile-desc
  (let ((pchk (validate-profile-patch-alist patch #f)))
    (unless (eq? pchk 'ok)
      (error "apply-serving-patch-alist: invalid profile patch" pchk)))
  (using (s base :- serving-profile-desc)
    (let ((get (lambda (k defv)
                 (let ((c (assq k patch)))
                   (if c (cdr c) defv)))))
      (make-serving-profile-desc
        s.id
        (get 'weight-mem-mode s.weight-mem-mode)
        (get 'kv-dtype s.kv-dtype)
        (get 'ssm-state-dtype s.ssm-state-dtype)
        (get 'spec-window s.spec-window)
        (get 'prefill-chunk-tokens s.prefill-chunk-tokens)
        (get 'tier3-enabled? s.tier3-enabled?)
        (get 'ssm-ring-max-mib s.ssm-ring-max-mib)
        (get 'reserved-active-ssm-slots s.reserved-active-ssm-slots)
        (get 'require-poo-contract? s.require-poo-contract?)
        (get 'require-audit-0ulp? s.require-audit-0ulp?)
        (get 'require-formal-proof? s.require-formal-proof?)))))

;;; Compose `(Model x Hardware x KernelRules x Serving)` under Band-5 Governance Floor.
(def (compose-runtime-profile (mp : model-profile-desc)
                              (hp : hardware-profile-desc)
                              (rules : :list)
                              (sp : serving-profile-desc)
                              (floor-poo? : :boolean := #t)
                              (floor-0ulp? : :boolean := #f)
                              (floor-formal? : :boolean := #f)
                              (actual-ssm-pool-slots : :fixnum := -1)
                              (generation : :fixnum := 1)
                              (conc-p : concurrency-profile-desc := +ref-concurrency-default+)
                              (mem-p : memory-envelope-desc := +ref-mem-envelope-unbounded+))
  => compiled-runtime-profile
  (when (fx< generation 0)
    (error "compose-runtime-profile: generation must be non-negative" generation))
  (using ((m mp :- model-profile-desc)
          (h hp :- hardware-profile-desc)
          (s sp :- serving-profile-desc))
    (let* (;; Band-5 monotonic meet: lower layers may ONLY tighten, NEVER weaken!
           (req-poo?    (or floor-poo? s.require-poo-contract?))
           (req-0ulp?   (or floor-0ulp? s.require-audit-0ulp?))
           (req-formal? (or floor-formal? s.require-formal-proof?))
           ;; Audit0ULP strictly latches decoupled SSM state to FP32!
           (eff-ssm-dt  (if req-0ulp? 'f32 s.ssm-state-dtype))
           (eff-ring-mb (min s.ssm-ring-max-mib h.ssm-ring-max-mib))
           (ring-rows   (if (and m.decoupled-ssm? (fx> m.ssm-slot-bytes 0))
                          (derive-ssm-ring-max-rows eff-ring-mb m.ssm-slot-bytes)
                          0))
           (pool-slots  (cond
                          ((fx>= actual-ssm-pool-slots 0) actual-ssm-pool-slots)
                          ((and m.decoupled-ssm? (fx> m.ssm-slot-bytes 0))
                           (derive-ssm-ring-max-rows h.ssm-pool-mib m.ssm-slot-bytes))
                          (else 0)))
           (spine-cap   (if m.decoupled-ssm?
                          (derive-spine-ssm-slot-cap pool-slots s.reserved-active-ssm-slots)
                          0))
           (eff-spec-w  (if (fx>= s.spec-window 0) s.spec-window m.default-spec-window))
           (eff-chunk   (if (fx> s.prefill-chunk-tokens 0)
                          s.prefill-chunk-tokens
                          m.default-prefill-chunk))
           (prov        (list (cons 'model m.id)
                              (cons 'hardware h.id)
                              (cons 'serving s.id)
                              (cons 'band5-clamped-ssm-f32? (and req-0ulp? (not (eq? s.ssm-state-dtype 'f32))))
                              (cons 'band5-clamped-0ulp?    (and floor-0ulp? (not s.require-audit-0ulp?)))
                              (cons 'hw-clamped-ring-mib?   (fx< h.ssm-ring-max-mib s.ssm-ring-max-mib))))
           (draft       (make-compiled-runtime-profile
                          m.id h.id s.id
                          h.backend h.silicon-target h.max-sram-bytes
                          m.state-kind m.decoupled-ssm? m.ssm-slot-bytes m.kv-block-bytes
                          m.n-layers m.weight-dtype
                          s.weight-mem-mode s.kv-dtype eff-ssm-dt
                          m.prefix-publish-policy m.tier3-cartridge-mode
                          s.tier3-enabled? h.tier3-disk-mib
                          eff-spec-w eff-chunk h.host-workers
                          pool-slots eff-ring-mb ring-rows
                          s.reserved-active-ssm-slots spine-cap
                          req-poo? req-0ulp? req-formal?
                          rules m.weight-roles prov 0 generation
                          conc-p mem-p))
           (dig         (compute-profile-bundle-digest draft)))
      (make-compiled-runtime-profile
        m.id h.id s.id
        h.backend h.silicon-target h.max-sram-bytes
        m.state-kind m.decoupled-ssm? m.ssm-slot-bytes m.kv-block-bytes
        m.n-layers m.weight-dtype
        s.weight-mem-mode s.kv-dtype eff-ssm-dt
        m.prefix-publish-policy m.tier3-cartridge-mode
        s.tier3-enabled? h.tier3-disk-mib
        eff-spec-w eff-chunk h.host-workers
        pool-slots eff-ring-mb ring-rows
        s.reserved-active-ssm-slots spine-cap
        req-poo? req-0ulp? req-formal?
        rules m.weight-roles prov dig generation
        conc-p mem-p))))

;;; Fail-closed bundle validator mirroring Quint `invAll`.
;;; Returns `'ok` or `(list 'invalid reason detail)`.
(def (validate-compiled-runtime-profile (p : compiled-runtime-profile))
  (using (cp p :- compiled-runtime-profile)
    (let ((expected-dig (compute-profile-bundle-digest cp)))
      (cond
        ((not cp.require-poo-contract?)
         (list 'invalid 'governance-floor-weakened "Band-5 require-poo-contract? cannot be #f"))
        ((fx< cp.generation 0)
         (list 'invalid 'invalid-generation "generation must be non-negative"))
        ((fx<= cp.max-sram-bytes 0)
         (list 'invalid 'invalid-sram-ceiling "max-sram-bytes must be positive"))
        ((fx<= cp.n-layers 0)
         (list 'invalid 'invalid-layer-count "n-layers must be positive"))
        ((fx<= cp.host-workers 0)
         (list 'invalid 'invalid-host-workers "host-workers must be positive"))
        ((fx< cp.spec-window 0)
         (list 'invalid 'invalid-spec-window "spec-window must be non-negative"))
        ((fx<= cp.prefill-chunk-tokens 0)
         (list 'invalid 'invalid-prefill-chunk-tokens "prefill-chunk-tokens must be positive"))
        ((not (memq cp.kv-dtype '(auto f32 f16 q8_0)))
         (list 'invalid 'invalid-kv-dtype "kv-dtype must be auto, f32, f16, or q8_0"))
        ((not (memq cp.ssm-state-dtype '(f32 f16 q8_0)))
         (list 'invalid 'invalid-ssm-state-dtype "ssm-state-dtype must be f32, f16, or q8_0"))
        ((null? cp.weight-roles)
         (list 'invalid 'empty-weight-roles "Model profile must bind >= 1 canonical weight role"))
        ((and cp.require-audit-0ulp? (not (eq? cp.ssm-state-dtype 'f32)))
         (list 'invalid 'audit-0ulp-ssm-dtype-violation "Audit0ULP requires f32 SSM state"))
        ((or (fx< cp.ssm-pool-slots 0) (fx< cp.ssm-ring-max-mib 0)
             (fx< cp.ssm-ring-max-rows 0) (fx< cp.spine-ssm-slot-cap 0)
             (fx< cp.reserved-active-ssm-slots 0))
         (list 'invalid 'negative-ssm-budget "SSM budget fields must be non-negative"))
        ((and cp.decoupled-ssm?
              (fx> cp.ssm-slot-bytes 0)
              (> (* cp.ssm-ring-max-rows cp.ssm-slot-bytes)
                 (* cp.ssm-ring-max-mib 1024 1024)))
         (list 'invalid 'ssm-ring-budget-overflow "ssm-ring-max-rows * slot-bytes exceeds ring budget"))
        ((and cp.decoupled-ssm?
              (fx> cp.spine-ssm-slot-cap
                   (derive-spine-ssm-slot-cap cp.ssm-pool-slots cp.reserved-active-ssm-slots)))
         (list 'invalid 'spine-slot-cap-overflow "spine-ssm-slot-cap exceeds pool - reserved active slots"))
        ((or (= cp.bundle-digest 0) (not (= cp.bundle-digest expected-dig)))
         (list 'invalid 'bundle-digest-mismatch "FNV-64 profile bundle digest mismatch"))
        ((not (eq? (validate-concurrency-profile-desc cp.concurrency-policy) 'ok))
         (validate-concurrency-profile-desc cp.concurrency-policy))
        ((not (eq? (validate-memory-envelope-desc cp.memory-envelope) 'ok))
         (validate-memory-envelope-desc cp.memory-envelope))
        ((not (let ((sel (select-kernel-dispatch-rule
                           cp.dispatch-rules 'fused-swiglu cp.weight-dtype
                           (if cp.require-audit-0ulp? 'audit 'fast)
                           5 17408 cp.max-sram-bytes cp.require-audit-0ulp?)))
                (and (fx<= (kernel-dispatch-rule-sram-bytes sel) cp.max-sram-bytes)
                     (or (not cp.require-audit-0ulp?)
                         (kernel-dispatch-rule-audit-0ulp-ok? sel)))))
         (list 'invalid 'kernel-dispatch-custody-violation "Selected kernel rule violates SRAM or Audit0ULP"))
        (else 'ok)))))

(def (compiled-runtime-profile->sexpr (p : compiled-runtime-profile)) => :list
  (using (cp p :- compiled-runtime-profile)
    `(runtime-profile
       (model-id ,cp.model-id)
       (hardware-id ,cp.hardware-id)
       (serving-id ,cp.serving-id)
       (backend ,cp.backend)
       (silicon-target ,cp.silicon-target)
       (max-sram-bytes ,cp.max-sram-bytes)
       (state-kind ,cp.state-kind)
       (decoupled-ssm? ,cp.decoupled-ssm?)
       (ssm-slot-bytes ,cp.ssm-slot-bytes)
       (kv-block-bytes ,cp.kv-block-bytes)
       (n-layers ,cp.n-layers)
       (weight-dtype ,cp.weight-dtype)
       (weight-mem-mode ,cp.weight-mem-mode)
       (kv-dtype ,cp.kv-dtype)
       (ssm-state-dtype ,cp.ssm-state-dtype)
       (prefix-publish-policy ,cp.prefix-publish-policy)
       (tier3-cartridge-mode ,cp.tier3-cartridge-mode)
       (tier3-enabled? ,cp.tier3-enabled?)
       (tier3-disk-mib ,cp.tier3-disk-mib)
       (spec-window ,cp.spec-window)
       (prefill-chunk-tokens ,cp.prefill-chunk-tokens)
       (host-workers ,cp.host-workers)
       (ssm-pool-slots ,cp.ssm-pool-slots)
       (ssm-ring-max-mib ,cp.ssm-ring-max-mib)
       (ssm-ring-max-rows ,cp.ssm-ring-max-rows)
       (reserved-active-ssm-slots ,cp.reserved-active-ssm-slots)
       (spine-ssm-slot-cap ,cp.spine-ssm-slot-cap)
       (require-poo-contract? ,cp.require-poo-contract?)
       (require-audit-0ulp? ,cp.require-audit-0ulp?)
       (require-formal-proof? ,cp.require-formal-proof?)
       (dispatch-rules-count ,(length cp.dispatch-rules))
       (weight-roles-count ,(length cp.weight-roles))
       (concurrency ,(concurrency-profile-desc->sexpr cp.concurrency-policy))
       (memory-envelope ,(memory-envelope-desc->sexpr cp.memory-envelope))
       (bundle-digest ,cp.bundle-digest)
       (generation ,cp.generation))))

;;; =========================================================================
;;; 4. Built-in Canonical Reference Model & Serving Profiles
;;;    (Hardware & Kernel Dispatch Rules live exclusively in `profiles/platforms/`.)
;;; =========================================================================

(def +ref-model-qwen35-27b-ptq1+
  (make-model-profile-desc
    'qwen35-27b-ptq1 'hybrid-ssm 2 #t
    44826624 ;; 42.75 MiB Q8_0 decoupled SSM slot across 48 GDN layers
    2228224  ;; ~2.12 MiB per 64-token paged KV slab across 16 GQA layers
    64 'ptq1_0 'exact-boundary 'kslab-plus-kssm 4 512
    '(embed lm-head norm-att ssm-qkv ssm-z ssm-conv1d ssm-a-log ssm-dt-bias ssm-out
      attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down)))

(def +ref-model-qwen25-3b-gqa+
  (make-model-profile-desc
    'qwen25-3b-gqa 'gqa-dense 0 #f
    0 294912 36 'q4_0 'block-aligned 'kslab-only 4 512
    '(embed lm-head norm-att attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down)))

(def +ref-model-deepseek-mla-moe+
  (make-model-profile-desc
    'deepseek-mla-moe 'mla-moe 1 #f
    0 524288 61 'fp8_e4m3 'block-aligned 'kslab-only 4 512
    '(embed lm-head norm-att mla-kv-a mla-kv-b mla-q-a mla-q-b attn-o moe-router moe-experts)))

(def +ref-model-llama-gqa+
  (make-model-profile-desc
    'llama-gqa 'gqa-dense 0 #f
    0 524288 32 'q4_0 'block-aligned 'kslab-only 4 512
    '(embed lm-head norm-att attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down)))

(def +ref-serving-audit-0ulp+
  (make-serving-profile-desc 'serving-audit-0ulp 'mmap-q2t 'q8_0 'f32 4 512 #t 512 4 #t #t #f))

(def +ref-serving-fast-commodity+
  (make-serving-profile-desc 'serving-fast-commodity 'mmap-q2t 'q8_0 'q8_0 4 512 #t 512 4 #t #f #f))

(def (lookup-reference-model-profile (id : :symbol))
  (case id
    ((qwen35-27b-ptq1)  +ref-model-qwen35-27b-ptq1+)
    ((qwen25-3b-gqa)    +ref-model-qwen25-3b-gqa+)
    ((deepseek-mla-moe) +ref-model-deepseek-mla-moe+)
    ((llama-gqa)        +ref-model-llama-gqa+)
    (else #f)))

(def (lookup-reference-hardware-profile (id : :symbol))
  (case id
    ((portable-cpu-32gb) +ref-hw-portable-cpu-32gb+)
    (else #f)))

(def (lookup-reference-kernel-rules (_target-id : :symbol)) => :list
  +portable-cpu-rules+)

;;; =========================================================================
;;; 5. Unified Atomic Profile Bundle Wire Packing, FNV-64 Digests & Provenance
;;; =========================================================================

(def +rpolicy-magic+   #x4B52504C) ;; "KRPL" matching `kont_profile_bundle.h`
(def +rpolicy-version+ 1)
(def +pbundle-magic+   #x4B50424E) ;; "KPBN" matching `kont_profile_bundle.h`
(def +pbundle-version+ 1)

(def (policy-dtype-sym->code (sym : :symbol)) => :fixnum
  (case sym
    ((f32)  0)
    ((f16)  1)
    ((q8_0) 2)
    ((auto) 3)
    (else   (error "Unknown runtime policy dtype" sym))))

;;; Pack a `compiled-runtime-profile` into the 14-word `kont_runtime_policy_t`
;;; wire vector matching `kont_profile_bundle_install_atomic_u32`.
(def (pack-runtime-policy-u32 (cp : compiled-runtime-profile))
  (using (c cp :- compiled-runtime-profile)
    (using (conc c.concurrency-policy :- concurrency-profile-desc)
      (using (mem c.memory-envelope :- memory-envelope-desc)
        (let* ((flags (fxior (if c.tier3-enabled? 1 0)
                             (if mem.preempt-on-hard? 2 0)
                             (if c.require-poo-contract? 4 0)
                             (if c.require-audit-0ulp? 8 0)
                             (if c.require-formal-proof? 16 0)))
               (vec   (make-u32vector 14 0)))
          (u32vector-set! vec 0  (fxmax 0 c.ssm-ring-max-rows))
          (u32vector-set! vec 1  (fxmax 0 c.spine-ssm-slot-cap))
          (u32vector-set! vec 2  (policy-dtype-sym->code c.kv-dtype))
          (u32vector-set! vec 3  (policy-dtype-sym->code c.ssm-state-dtype))
          (u32vector-set! vec 4  (fxmax 0 c.spec-window))
          (u32vector-set! vec 5  (fxmax 32 c.prefill-chunk-tokens))
          (u32vector-set! vec 6  (fxmax 0 mem.max-unified-mb))
          (u32vector-set! vec 7  (fxmax 50 mem.soft-pct))
          (u32vector-set! vec 8  (fxmax 51 mem.hard-pct))
          (u32vector-set! vec 9  (fxmax 52 mem.crit-pct))
          (u32vector-set! vec 10 (fxmax 0 mem.rolling-cold-layers))
          (u32vector-set! vec 11 flags)
          (u32vector-set! vec 12 (fxmax 1 conc.pool-workers))
          (u32vector-set! vec 13 (fxmax 0 conc.kv-slice-slabs))
          vec)))))

;;; Bit-exact mirror of `kont_runtime_policy_digest_fnv64` in C11.
(def (runtime-policy-digest-fnv64 (cp : compiled-runtime-profile)) => :integer
  (let* ((vec (pack-runtime-policy-u32 cp))
         (h0  (prof-fnv64-mix-u32
                (prof-fnv64-mix-u32 +prof-fnv64-offset+ +rpolicy-magic+)
                +rpolicy-version+)))
    (let lp ((i 0) (h h0))
      (if (fx>= i 14)
        (if (= h 0) 1 h)
        (lp (fx+ i 1) (prof-fnv64-mix-u32 h (u32vector-ref vec i)))))))

;;; Bit-exact mirror of `kont_profile_bundle_digest_fnv64` in C11.
(def (unified-profile-bundle-digest-fnv64 (wbt-digest : :integer)
                                          (plan-digest : :integer)
                                          (kdt-digest : :integer)
                                          (policy-digest : :integer)
                                          (require-0ulp? : :boolean))
  => :integer
  (let* ((h0 (prof-fnv64-mix-u32
               (prof-fnv64-mix-u32 +prof-fnv64-offset+ +pbundle-magic+)
               +pbundle-version+))
         (h1 (prof-fnv64-mix-u64 h0 wbt-digest))
         (h2 (prof-fnv64-mix-u64 h1 plan-digest))
         (h3 (prof-fnv64-mix-u64 h2 kdt-digest))
         (h4 (prof-fnv64-mix-u64 h3 policy-digest))
         (h5 (prof-fnv64-mix-u32 h4 (if require-0ulp? 1 0))))
    (if (= h5 0) 1 h5)))

;;; Structured provenance, computed resource budgets, SRAM headroom, and
;;; Band-5 clamps for automated tuners & diagnostic inspection.
(def (explain-compiled-runtime-profile (cp : compiled-runtime-profile)) => :list
  (using (c cp :- compiled-runtime-profile)
    (let* ((max-rule-sram
            (let lp ((rs c.dispatch-rules) (mx 0))
              (if (null? rs)
                mx
                (using (kr (car rs) :- kernel-dispatch-rule)
                  (lp (cdr rs) (if (and (or (not c.require-audit-0ulp?) kr.audit-0ulp-ok?)
                                        (fx> kr.sram-bytes mx)
                                        (fx<= kr.sram-bytes c.max-sram-bytes))
                                 kr.sram-bytes mx))))))
           (kdt-dig (kernel-dispatch-table-digest-fnv64
                      c.dispatch-rules c.max-sram-bytes c.require-audit-0ulp?))
           (pol-dig (runtime-policy-digest-fnv64 c))
           (band5-clamps
            (append
              (if c.require-poo-contract? '(require-poo-contract-enforced) '())
              (if c.require-audit-0ulp?
                (if c.decoupled-ssm?
                  '(audit-0ulp-enforced ssm-state-clamped-f32)
                  '(audit-0ulp-enforced))
                '())
              (if c.require-formal-proof? '(formal-proof-enforced) '()))))
      `((model-id . ,c.model-id)
        (hardware-id . ,c.hardware-id)
        (serving-id . ,c.serving-id)
        (backend . ,c.backend)
        (silicon-target . ,c.silicon-target)
        (generation . ,c.generation)
        (provenance . ,c.provenance)
        (budgets . ((max-sram-bytes . ,c.max-sram-bytes)
                    (peak-eligible-rule-sram-bytes . ,max-rule-sram)
                    (sram-headroom-bytes . ,(fx- c.max-sram-bytes max-rule-sram))
                    (ssm-pool-slots . ,c.ssm-pool-slots)
                    (ssm-ring-max-mib . ,c.ssm-ring-max-mib)
                    (ssm-ring-max-rows . ,c.ssm-ring-max-rows)
                    (spine-ssm-slot-cap . ,c.spine-ssm-slot-cap)))
        (band5-clamps . ,band5-clamps)
        (digests . ((bundle-digest . ,c.bundle-digest)
                    (kdt-digest . ,kdt-dig)
                    (policy-digest . ,pol-dig)))))))
