;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live POO-lowered AOT Runtime Profile Controller (`server/scheduler-plane/features/speculative-cascade/runtime-profile.ss`):
;;;   Bridges `profiles/inference/runtime-core.ss` with `kontinuum-serve`
;;;   startup, online hot-swap self-tuning, `/health`, and `/metrics`.
;;;
;;;   Derives structural Model/Hardware/Kernel/Serving profiles directly from
;;;   loaded C11 geometry (ZERO `arch_name` string switches!), parses operator
;;;   `KONTINUUM_*` env overrides ONCE before enforcing the Band-5 monotonic
;;;   governance floor, validates fail-closed, and exposes zero-alloc getters
;;;   for `continuation-vm-spec.ss`, `serve-types.ss`, and `metrics-routes.ss`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defmethod)
        (only-in :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
                 substrate-active-execution-platform
                 substrate-profile-bundle-reset!
                 substrate-profile-bundle-install-atomic-u32!
                 substrate-profile-bundle-active-digest
                 substrate-profile-bundle-active-policy-digest
                 substrate-profile-bundle-active-generation
                 substrate-profile-bundle-rollback!
                 substrate-profile-bundle-rollback-count)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache)

(export install-server-runtime-profile!
        hotswap-server-runtime-profile!
        hotswap-server-spec-policy!
        rollback-server-runtime-profile!
        reset-server-runtime-profile!
        active-runtime-profile
        active-spec-policy
        active-concurrency-policy
        active-memory-envelope
        active-ssm-ring-max-mb
        active-ssm-ring-max-rows
        active-spine-ssm-reserved-slots
        active-kernel-dispatch-rule
        register-backend-hw-template!
        register-platform-kernel-rules!
        set-server-gpu-batch-cap!
        server-gpu-batch-cap
        server-runtime-profile-hotswap-count
        server-runtime-profile-rollback-count
        runtime-profile-health-payload
        runtime-profile-metrics-payload
        RuntimeProfileTelemetryCollector.)

;; Tear-free immutable runtime-profile snapshot published atomically via CAS.
(defstruct runtime-profile-state
  (active-profile
   (spec-policy           : spec-policy-desc)
   (spec-policy-gen       : :fixnum)
   model-desc
   hw-desc
   (kernel-rules          : :list)
   serving-desc
   (concurrency-desc      : concurrency-profile-desc)
   (memory-envelope       : memory-envelope-desc)
   (floor-0ulp?           : :boolean)
   (ssm-pool-slots        : :fixnum)
   (plan-digest           : :integer)
   prev-profile
   prev-serving-desc
   (prev-concurrency-desc : concurrency-profile-desc)
   (prev-memory-envelope  : memory-envelope-desc))
  final: #t)

(def (%make-initial-runtime-profile-state) => runtime-profile-state
  (runtime-profile-state
    #f
    +spec-policy-gqa-code-edit+
    0
    #f
    #f
    '()
    #f
    +ref-concurrency-default+
    +ref-mem-envelope-unbounded+
    #f
    -1
    0
    #f
    #f
    +ref-concurrency-default+
    +ref-mem-envelope-unbounded+))

(def %runtime-profile-state-ab
  (make-atomic-box (%make-initial-runtime-profile-state)))

(def (%rp-state-ref) => runtime-profile-state
  (:- (atomic-box-ref %runtime-profile-state-ab (memory-order acquire))
      runtime-profile-state))

(def (%rp-state-cas! (updater : :procedure)) => runtime-profile-state
  (let cas-loop ()
    (let* ((cur (%rp-state-ref))
           (nxt (:- (updater cur) runtime-profile-state))
           (prev (atomic-box-compare-and-swap!
                   %runtime-profile-state-ab cur nxt (memory-order acquire-release))))
      (if (eq? prev cur)
        nxt
        (cas-loop)))))

(def *server-gpu-batch-cap* (make-atomic-fxbox 384))

(def (set-server-gpu-batch-cap! (cap : :fixnum)) => :void
  (atomic-fxbox-set! *server-gpu-batch-cap* (fxmax 16 cap) (memory-order release))
  (void))

(def (server-gpu-batch-cap) => :fixnum
  (:- (atomic-fxbox-ref *server-gpu-batch-cap* (memory-order acquire)) :fixnum))

;; Compiled 128B cache-line-isolated `still-telemetry-sink` for profile swap counters.
(def %runtime-profile-tags '(runtime-profile-hotswaps runtime-profile-rollbacks))
(def (%make-runtime-profile-sink) (make-still-telemetry-sink 4 %runtime-profile-tags))
(def %runtime-profile-sink-ab (make-atomic-box (%make-runtime-profile-sink)))
(def %rp-slot-hotswaps  0)
(def %rp-slot-rollbacks 1)

(def (%rp-slot-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot
                  (atomic-box-ref %runtime-profile-sink-ab (memory-order acquire))
                  slot)))
    (fxmax 0 sum)))

(def (active-runtime-profile)
  (runtime-profile-state-active-profile (%rp-state-ref)))

(def (active-spec-policy) => spec-policy-desc
  (:- (runtime-profile-state-spec-policy (%rp-state-ref)) spec-policy-desc))

(def (install-c11-spec-policy! (pol : spec-policy-desc) (ring-rows : :fixnum) (gen : :fixnum)) => :boolean
  (let* ((words (spec-policy->u32vector pol ring-rows gen))
         (dig   (spec-policy-digest-fnv64 pol ring-rows gen)))
    (fx= (spec-policy-install-u32! words (u32vector-length words) dig) 1)))

(def (hotswap-server-spec-policy! (pol : spec-policy-desc))
  (let* ((st (%rp-state-ref))
         (cp (runtime-profile-state-active-profile st))
         (mp (runtime-profile-state-model-desc st))
         (ring-rows (if (compiled-runtime-profile? cp)
                      (compiled-runtime-profile-ssm-ring-max-rows cp)
                      0))
         (ssm-sb (if (model-profile-desc? mp)
                   (model-profile-desc-ssm-slot-bytes mp)
                   0))
         (next-gen (fx+ (runtime-profile-state-spec-policy-gen st) 1)))
    (validate-spec-policy! pol ssm-sb)
    (if (install-c11-spec-policy! pol ring-rows next-gen)
      (begin
        (%rp-state-cas!
          (lambda ((cur :- runtime-profile-state))
            (using (c cur :- runtime-profile-state)
              (runtime-profile-state
                c.active-profile pol (fx+ c.spec-policy-gen 1)
                c.model-desc c.hw-desc c.kernel-rules c.serving-desc
                c.concurrency-desc c.memory-envelope c.floor-0ulp?
                c.ssm-pool-slots c.plan-digest
                c.prev-profile c.prev-serving-desc
                c.prev-concurrency-desc c.prev-memory-envelope))))
        (values #t pol))
      (values #f '(invalid c11-spec-policy-rejected "C11 spec policy validator rejected install")))))

(def (active-concurrency-policy) => concurrency-profile-desc
  (:- (runtime-profile-state-concurrency-desc (%rp-state-ref)) concurrency-profile-desc))

(def (active-memory-envelope) => memory-envelope-desc
  (:- (runtime-profile-state-memory-envelope (%rp-state-ref)) memory-envelope-desc))

(def (server-runtime-profile-hotswap-count) => :fixnum
  (%rp-slot-sum %rp-slot-hotswaps))

(def (server-runtime-profile-rollback-count) => :fixnum
  (%rp-slot-sum %rp-slot-rollbacks))

(def (reset-server-runtime-profile!) => :void
  (substrate-profile-bundle-reset!)
  (c-kont-kernel-dispatch-reset)
  (spec-policy-reset!)
  (atomic-box-set! %runtime-profile-state-ab
                   (%make-initial-runtime-profile-state)
                   (memory-order release))
  (atomic-box-set! %runtime-profile-sink-ab (%make-runtime-profile-sink) (memory-order release))
  (unregister-frontier-lookahead-hook!)
  (actor-exec-reset!)
  (void))

(def %dtype-name->sym-table
  (let ((ht (make-hash-table)))
    (hash-put! ht "PTQ1_0"   'ptq1_0)
    (hash-put! ht "Q2T"      'q2t)
    (hash-put! ht "Q4_0"     'q4_0)
    (hash-put! ht "Q8_0"     'q8_0)
    (hash-put! ht "FP8_E4M3" 'fp8_e4m3)
    (hash-put! ht "MXFP4"    'mxfp4)
    (hash-put! ht "BF16"     'bf16)
    (hash-put! ht "F16"      'f16)
    ht))

(def (dtype-code->symbol (code : :fixnum)) => :symbol
  (or (hash-get %dtype-name->sym-table (dtype-name code)) 'f32))

(def %weight-mem-code->sym-vec '#(auto mmap-raw anonymous-q2t mmap-q2t))

(def (weight-mem-code->symbol (m : :fixnum)) => :symbol
  (if (and (fx>= m 0) (fx< m (vector-length %weight-mem-code->sym-vec)))
    (vector-ref %weight-mem-code->sym-vec m)
    'auto))

(def %ssm-state-code->sym-vec '#(f32 f16 q8_0))

(def (ssm-state-code->symbol (m : :fixnum)) => :symbol
  (if (and (fx>= m 0) (fx< m (vector-length %ssm-state-code->sym-vec)))
    (vector-ref %ssm-state-code->sym-vec m)
    'f32))

;;; Declarative O(1) extensible platform hardware template registry (`REQ-DELC-61`).
;;; Backends (Metal, CUDA, ROCm, Vulkan, Ascend, CPU-SIMD) register dynamically via
;;; `register-backend-hw-template!` and `"auto"` resolves from `(active-execution-platform)`.
(def %backend-hw-template-table-b
  (let ((ht (make-hash-table)))
    (hash-put! ht "metal"  (cons 'apple-metal-live  +ref-hw-apple8-m2pro-32gb+))
    (hash-put! ht "cuda"   (cons 'cuda-live         +ref-hw-cuda-sm89-24gb+))
    (hash-put! ht "rocm"   (cons 'rocm-live         +ref-hw-portable-cpu-32gb+))
    (hash-put! ht "vulkan" (cons 'vulkan-live       +ref-hw-portable-cpu-32gb+))
    (hash-put! ht "ascend" (cons 'ascend-live       +ref-hw-portable-cpu-32gb+))
    (hash-put! ht "cpu"    (cons 'portable-cpu-live +ref-hw-portable-cpu-32gb+))
    (make-atomic-box ht)))

(def %platform-kernel-rules-table-b
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'apple8-m2pro +apple8-m2pro-q2t-rules+)
    (hash-put! ht 'apple9-m3m4  +apple8-m2pro-q2t-rules+)
    (hash-put! ht 'cuda-sm89    +cuda-sm89-q2t-rules+)
    (hash-put! ht 'cuda-sm90    +cuda-sm90-h100-rules+)
    (make-atomic-box ht)))

(def (register-backend-hw-template! (bname : :string) (live-id : :symbol) (desc : hardware-profile-desc))
  (atomic-box-update! %backend-hw-template-table-b
    (lambda (cur)
      (let ((nxt (make-hash-table)))
        (hash-for-each (lambda (k v) (hash-put! nxt k v)) cur)
        (hash-put! nxt bname (cons live-id desc))
        nxt)))
  (void))

(def (register-platform-kernel-rules! (target-id : :symbol) (rules : :list))
  (atomic-box-update! %platform-kernel-rules-table-b
    (lambda (cur)
      (let ((nxt (make-hash-table-eq)))
        (hash-for-each (lambda (k v) (hash-put! nxt k v)) cur)
        (hash-put! nxt target-id rules)
        nxt)))
  (void))

(def (resolve-platform-kernel-rules (target-id : :symbol)) => :list
  (or (hash-get (atomic-box-ref %platform-kernel-rules-table-b 'acquire) target-id)
      +portable-cpu-rules+))

(def (%resolve-active-backend-name (bname : :string)) => :string
  (if (or (string=? bname "") (string=? bname "auto"))
    (let* ((plat (substrate-active-execution-platform))
           (pid  (and plat (.@ plat platform-id))))
      (if (symbol? pid) (symbol->string pid) "cpu"))
    bname))

(def (backend-name->hw-desc (bname : :string) (ssm-cap : :fixnum) (ssm-sb : :fixnum))
  => hardware-profile-desc
  (let* ((ssm-pool-mib (if (and (fx> ssm-cap 0) (fx> ssm-sb 0))
                         (max 64 (quotient (* ssm-cap ssm-sb) (* 1024 1024)))
                         4096))
         (disk-mib     (fxmax 0 (env-int "KONTINUUM_KV_DISK_MAX_MB" 1024)))
         (ring-mib     (fxmax 64 (env-int "KONTINUUM_SSM_RING_MAX_MB" 512)))
         (eff-bname    (%resolve-active-backend-name bname))
         (entry        (or (hash-get (atomic-box-ref %backend-hw-template-table-b 'acquire) eff-bname)
                           (cons 'portable-cpu-live +ref-hw-portable-cpu-32gb+)))
         (live-id      (car entry))
         (base         (cdr entry)))
    (using (h base :- hardware-profile-desc)
      (make-hardware-profile-desc
        live-id h.backend h.silicon-target h.max-sram-bytes h.ram-mib
        ssm-pool-mib ring-mib disk-mib h.host-workers))))

(def %state-kind-weight-roles
  (vector
    '(embed lm-head norm-att attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down)
    '(embed lm-head norm-att mla-kv-a mla-kv-b mla-q-a mla-q-b attn-o moe-router moe-experts)
    '(embed lm-head norm-att ssm-qkv ssm-z ssm-conv1d ssm-a-log ssm-dt-bias ssm-out
      attn-q attn-k attn-v attn-o ffn-gate ffn-up ffn-down)))

(def %state-kind-family-vec '#(gqa-dense mla-moe hybrid-ssm))

;;; Derive structural Model Profile strictly from loaded native geometry (zero arch_name switch).
(def (model->structural-profile-desc model) => model-profile-desc
  (let* ((sk        (c-kont-model-state-kind model))
         (sk-idx    (if (and (fx>= sk 0) (fx< sk 3)) sk 0))
         (dec?      (fx= (c-kont-model-ssm-decoupled model) 1))
         (ssm-sb    (if dec? (c-kont-model-ssm-pool-slot-bytes model) 0))
         (kv-bb     (c-kont-model-kv-block-bytes model))
         (nlayers   (fxmax 1 (c-kont-model-n-layers model)))
         (wdt       (dtype-code->symbol (c-kont-model-weight-dtype model)))
         (ne        (c-kont-model-n-routed-experts model))
         (base-fam  (vector-ref %state-kind-family-vec sk-idx))
         (fam       (cond
                     ((and (eq? base-fam 'gqa-dense) (fx> ne 0)) 'gqa-moe)
                     ((and (eq? base-fam 'hybrid-ssm) (fx> ne 0)) 'hybrid-ssm-moe)
                     (else base-fam)))
         (pub-pol   (if dec? 'exact-boundary 'block-aligned))
         (cart-mode (if dec? 'kslab-plus-kssm 'kslab-only))
         (roles     (vector-ref %state-kind-weight-roles sk-idx)))
    (make-model-profile-desc
      fam fam sk dec? ssm-sb kv-bb nlayers wdt pub-pol cart-mode 4 512 roles)))

(def (install-c11-kernel-dispatch-table! (cp : compiled-runtime-profile)
                                         (plan-digest : :integer := 0))
  => :boolean
  (using (c cp :- compiled-runtime-profile)
    (let* ((rules c.dispatch-rules)
           (n     (length rules)))
      (if (fx<= n 0)
        #f
        (let* ((kdt-words (pack-kernel-dispatch-rules-u32 rules))
               (kdt-dig   (kernel-dispatch-table-digest-fnv64
                            rules c.max-sram-bytes c.require-audit-0ulp?))
               (pol-words (pack-runtime-policy-u32 c))
               (pol-dig   (runtime-policy-digest-fnv64 c))
               (wbt-dig   (c-kont-weight-binding-active-digest))
               (bun-dig   (unified-profile-bundle-digest-fnv64
                            wbt-dig plan-digest kdt-dig pol-dig c.require-audit-0ulp?))
               (rc        (substrate-profile-bundle-install-atomic-u32!
                            kdt-words n c.max-sram-bytes
                            pol-words 14
                            (if c.require-audit-0ulp? 1 0)
                            c.generation
                            wbt-dig plan-digest kdt-dig pol-dig bun-dig)))
          (and (fx= rc 1)
               (= (c-kont-kernel-dispatch-active-digest) kdt-dig)
               (= (substrate-profile-bundle-active-digest) bun-dig)))))))

;;; Compile and atomically install the unified Runtime Profile for `st` at startup.
;;; Reads `KONTINUUM_*` operator env overrides ONCE before enforcing Band-5 governance floor.
(def (install-server-runtime-profile! (st : server-state)) => compiled-runtime-profile
  (using (s st :- server-state)
    (let* ((mp        (model->structural-profile-desc s.model))
           (bname     (c-kont-engine-backend-name s.engine))
           (ssm-cap   (emmu-arena-ssm-capacity s.arena))
           (ssm-sb    (model-profile-desc-ssm-slot-bytes mp))
           (hp        (backend-name->hw-desc bname ssm-cap ssm-sb))
           (rules     (resolve-platform-kernel-rules (hardware-profile-desc-silicon-target hp)))
           (audit?    (or (fx= s.deterministic-gemm 1)
                          (fx> (env-int "KONTINUUM_REQUIRE_0ULP" 0) 0)))
           (ring-mib  (fxmax 64 (env-int "KONTINUUM_SSM_RING_MAX_MB" 512)))
           (res-slots (fxmax 1 (env-int "KONTINUUM_SPINE_SSM_RESERVED" 4)))
           (spec-w    (fxmax 0 (fxmin 16 (env-int "KONTINUUM_SPEC_WINDOW" 4))))
           (kv-dt     (dtype-code->symbol (c-kont-model-kv-dtype s.model)))
           (wmode     (weight-mem-code->symbol (c-kont-model-weight-mem-mode s.model)))
           (ssm-dt    (ssm-state-code->symbol (c-kont-model-ssm-state-mode s.model)))
           (disk-dir  (host-env-get "KONTINUUM_KV_DISK_DIR" #f))
           (tier3?    (and (string? disk-dir) (fx> (string-length disk-dir) 0)))
           (sp        (make-serving-profile-desc
                        (if audit? 'serving-audit-0ulp 'serving-fast-commodity)
                        wmode kv-dt ssm-dt spec-w (fxmax 64 s.prefill-chunk)
                        tier3? ring-mib res-slots #t audit? #f))
           (pool-w    (fxmax 1 (fxmin 32 (env-int "KONTINUUM_TOOLCHAIN_WORKERS" 4))))
           (kv-slice  (fxmax 0 (fxmin 2048 (env-int "KONTINUUM_KV_SLICE_SLABS" 192))))
           (io-lanes  (fxmax 0 (fxmin 4 (env-int "KONTINUUM_IO_PREFETCH_LANES" 1))))
           (conc-p    (make-concurrency-profile-desc
                        'live-fanout-policy pool-w 64 4 4 4 64 2 2 kv-slice io-lanes 1))
           (max-mem   (fxmax 0 (env-int "KONTINUUM_MAX_MEM_MB" (memory-governor-budget-mb))))
           (soft-p    (fxmax 50 (fxmin 95 (env-int "KONTINUUM_MEM_SOFT_PCT" 80))))
           (hard-p    (fxmax (fx+ soft-p 1) (fxmin 98 (env-int "KONTINUUM_MEM_HARD_PCT" 92))))
           (crit-p    (fxmax (fx+ hard-p 1) (fxmin 100 (env-int "KONTINUUM_MEM_CRIT_PCT" 98))))
           (probe-ms  (fxmax 10 (fxmin 5000 (env-int "KONTINUUM_MEM_PROBE_MS" 250))))
           (roll-cold (fxmax 0 (fxmin 128 (env-int "KONTINUUM_ROLLING_COLD_LAYERS" 0))))
           (mem-p     (make-memory-envelope-desc
                        (if (fx> max-mem 0) 'live-mem-bounded 'live-mem-unbounded)
                        max-mem soft-p hard-p crit-p probe-ms #t roll-cold))
           (plan-dig  (c-kont-engine-active-plan-digest s.engine))
           (cp        (compose-runtime-profile
                        mp hp rules sp #t audit? #f ssm-cap 1 conc-p mem-p))
           (chk       (validate-compiled-runtime-profile cp)))
      (unless (eq? chk 'ok)
        (error "Fail-closed rejection installing server runtime profile" chk))
      (substrate-profile-bundle-reset!)
      (spec-policy-reset!)
      (unless (install-c11-kernel-dispatch-table! cp plan-dig)
        (error "Fail-closed C11 rejection installing unified profile bundle"))
      (let* ((ne     (c-kont-model-n-routed-experts s.model))
             (spec-p (using ((m mp :- model-profile-desc)
                             (c cp :- compiled-runtime-profile))
                       (derive-spec-policy-from-geometry
                         m.decoupled-ssm? m.ssm-slot-bytes c.ssm-ring-max-mib max-mem ne)))
             (ring-rows (compiled-runtime-profile-ssm-ring-max-rows cp)))
        (unless (install-c11-spec-policy! spec-p ring-rows 1)
          (error "Fail-closed C11 rejection installing compiled speculation policy"
                 (spec-policy-desc-id spec-p)))
        (atomic-box-set!
          %runtime-profile-state-ab
          (runtime-profile-state
            cp spec-p 1 mp hp rules sp conc-p mem-p audit? ssm-cap plan-dig
            #f #f +ref-concurrency-default+ +ref-mem-envelope-unbounded+)
          (memory-order release))
        (if (fx> ne 0)
          (register-frontier-lookahead-hook!
            (lambda (_f drafted _pid)
              (moe-strata-wave-step! 0 drafted)
              (void)))
          (unregister-frontier-lookahead-hook!)))
      (actor-exec-install-policy! conc-p mem-p)
      (apply-memory-envelope-policy! mem-p)
      cp)))

;;; Safe atomic self-tuning hot-swap: validates `patch-alist` against `hot-swappable?`
;;; schema slots across serving, concurrency, and memory-envelope axes, preserves
;;; Band-5 monotonic floor, increments generation, and swaps atomically via CAS.
;;; Returns `(values #t compiled-profile)` on success or `(values #f error-reason)` fail-closed.
(def (hotswap-server-runtime-profile! (patch-alist : :list))
  (let* ((st  (%rp-state-ref))
         (cur (runtime-profile-state-active-profile st)))
    (if (not (compiled-runtime-profile? cur))
      (values #f '(invalid profile-not-installed "install-server-runtime-profile! not yet called"))
      (let ((pchk (validate-profile-patch-alist patch-alist #t)))
        (if (not (eq? pchk 'ok))
          (values #f pchk)
          (using (s st :- runtime-profile-state)
            (let* ((next-sp   (apply-serving-patch-alist s.serving-desc patch-alist))
                   (next-conc (apply-concurrency-patch-alist s.concurrency-desc patch-alist))
                   (next-mem  (apply-memory-envelope-patch-alist s.memory-envelope patch-alist))
                   (next-gen  (fx+ (compiled-runtime-profile-generation cur) 1))
                   (next-cp   (compose-runtime-profile
                                s.model-desc
                                s.hw-desc
                                s.kernel-rules
                                next-sp
                                #t
                                s.floor-0ulp?
                                #f
                                s.ssm-pool-slots
                                next-gen
                                next-conc
                                next-mem))
                   (vchk      (validate-compiled-runtime-profile next-cp)))
              (if (or (not (eq? vchk 'ok))
                      (not (install-c11-kernel-dispatch-table! next-cp s.plan-digest)))
                (values #f (if (eq? vchk 'ok)
                             '(invalid c11-bundle-install-failed "C11 unified profile bundle validator rejected install")
                             vchk))
                (begin
                  (%rp-state-cas!
                    (lambda ((latest :- runtime-profile-state))
                      (using (l latest :- runtime-profile-state)
                        (runtime-profile-state
                          next-cp l.spec-policy l.spec-policy-gen
                          l.model-desc l.hw-desc l.kernel-rules
                          next-sp next-conc next-mem
                          l.floor-0ulp? l.ssm-pool-slots l.plan-digest
                          cur s.serving-desc s.concurrency-desc s.memory-envelope))))
                  (actor-exec-install-policy! next-conc next-mem)
                  (apply-memory-envelope-policy! next-mem)
                  (telemetry-sink-record-slot!
                    (atomic-box-ref %runtime-profile-sink-ab (memory-order acquire))
                    %rp-slot-hotswaps 1)
                  (values #t next-cp))))))))))

;;; O(1) atomic rollback to the immediately prior profile bundle generation
;;; (restores BOTH C11 bundle/KDT and Scheme serving/concurrency/memory policies).
(def (rollback-server-runtime-profile!)
  (let* ((st   (%rp-state-ref))
         (cur  (runtime-profile-state-active-profile st))
         (prev (runtime-profile-state-prev-profile st)))
    (if (or (not (compiled-runtime-profile? cur))
            (not (compiled-runtime-profile? prev)))
      (values #f '(invalid no-previous-bundle "No prior profile bundle generation available for rollback"))
      (if (not (fx= (substrate-profile-bundle-rollback!) 1))
        (values #f '(invalid c11-bundle-rollback-rejected "C11 bundle rollback refused fail-closed"))
        (using (s st :- runtime-profile-state)
          (let ((prev-srv  s.prev-serving-desc)
                (prev-conc s.prev-concurrency-desc)
                (prev-mem  s.prev-memory-envelope))
            (%rp-state-cas!
              (lambda ((latest :- runtime-profile-state))
                (using (l latest :- runtime-profile-state)
                  (runtime-profile-state
                    prev l.spec-policy l.spec-policy-gen
                    l.model-desc l.hw-desc l.kernel-rules
                    prev-srv prev-conc prev-mem
                    l.floor-0ulp? l.ssm-pool-slots l.plan-digest
                    cur s.serving-desc s.concurrency-desc s.memory-envelope))))
            (actor-exec-install-policy! prev-conc prev-mem)
            (apply-memory-envelope-policy! prev-mem)
            (telemetry-sink-record-slot!
              (atomic-box-ref %runtime-profile-sink-ab (memory-order acquire))
              %rp-slot-rollbacks 1)
            (values #t prev)))))))

;;; Zero-alloc hot-path getters for `continuation-vm-spec.ss` & `serve-types.ss`.
(def (active-ssm-ring-max-mb) => :fixnum
  (let ((cp (active-runtime-profile)))
    (if (compiled-runtime-profile? cp)
      (using (c cp :- compiled-runtime-profile)
        c.ssm-ring-max-mib)
      (fxmax 64 (env-int "KONTINUUM_SSM_RING_MAX_MB" 512)))))

(def (active-ssm-ring-max-rows (ssm-slot-bytes : :fixnum)) => :fixnum
  (if (fx<= ssm-slot-bytes 0)
    0
    (fxmax 8 (derive-ssm-ring-max-rows (active-ssm-ring-max-mb) ssm-slot-bytes))))

(def (active-spine-ssm-reserved-slots) => :fixnum
  (let ((cp (active-runtime-profile)))
    (if (compiled-runtime-profile? cp)
      (using (c cp :- compiled-runtime-profile)
        c.reserved-active-ssm-slots)
      4)))

(def (active-kernel-dispatch-rule (op : :symbol) (dtype : :symbol)
                                  (regime : :symbol) (b : :fixnum) (n : :fixnum))
  => kernel-dispatch-rule
  (let ((cp (active-runtime-profile)))
    (if (compiled-runtime-profile? cp)
      (using (c cp :- compiled-runtime-profile)
        (select-kernel-dispatch-rule
          c.dispatch-rules op dtype regime b n c.max-sram-bytes c.require-audit-0ulp?))
      +genesis-0ulp-kernel-rule+)))

(def (tunable-slot-names) => :list
  (let lp ((rest +runtime-profile-slot-schema+) (acc '() :- :list))
    => :list
    (cond
      ((null? rest) (reverse acc))
      ((profile-slot-meta-hot-swappable? (car rest))
       (lp (cdr rest) (cons (symbol->string (profile-slot-meta-name (car rest))) acc)))
      (else (lp (cdr rest) acc)))))

(def (runtime-profile-health-payload)
  (let* ((st (%rp-state-ref))
         (cp (runtime-profile-state-active-profile st)))
    (if (not (compiled-runtime-profile? cp))
      (hash ("installed" #f)
            ("generation" 0)
            ("hotswaps" (server-runtime-profile-hotswap-count)))
      (using (c cp :- compiled-runtime-profile)
        (hash ("installed" #t)
              ("model_profile" (symbol->string c.model-id))
              ("hardware_profile" (symbol->string c.hardware-id))
              ("silicon_target" (symbol->string c.silicon-target))
              ("generation" c.generation)
              ("hotswaps" (server-runtime-profile-hotswap-count))
              ("bundle_digest" (number->string c.bundle-digest 16))
              ("require_poo_contract" c.require-poo-contract?)
              ("require_audit_0ulp" c.require-audit-0ulp?)
              ("ssm_ring_max_mib" c.ssm-ring-max-mib)
              ("ssm_ring_max_rows" c.ssm-ring-max-rows)
              ("spine_ssm_slot_cap" c.spine-ssm-slot-cap)
              ("kernel_rules_count" (length c.dispatch-rules))
              ("c11_dispatch_rules" (c-kont-kernel-dispatch-active-rule-count))
              ("c11_dispatch_digest" (number->string (c-kont-kernel-dispatch-active-digest) 16))
              ("c11_bundle_digest" (number->string (substrate-profile-bundle-active-digest) 16))
              ("c11_bundle_policy_digest" (number->string (substrate-profile-bundle-active-policy-digest) 16))
              ("c11_bundle_generation" (substrate-profile-bundle-active-generation))
              ("c11_bundle_rollbacks" (substrate-profile-bundle-rollback-count))
              ("rollbacks" (server-runtime-profile-rollback-count))
              ("c11_weight_binding_entries" (c-kont-weight-binding-active-entry-count))
              ("c11_weight_binding_digest" (number->string (c-kont-weight-binding-active-digest) 16))
              ("spec_policy"
               (using (sp (runtime-profile-state-spec-policy st) :- spec-policy-desc)
                 (hash ("id" (symbol->string sp.id))
                       ("max_w" sp.max-w)
                       ("max_ngram" sp.max-ngram)
                       ("ssm_stride_low" sp.ssm-stride-low)
                       ("ssm_stride_high" sp.ssm-stride-high)
                       ("ssm_stride_thresh" sp.ssm-stride-thresh)
                       ("cohort_gate_pct" sp.cohort-gate-pct)
                       ("allow_hetero_hijack" sp.allow-hetero-hijack?)
                       ("max_verify_rows" sp.max-verify-rows)
                       ("fair_share_concurrent" sp.fair-share-concurrent?)
                       ("gpu_batch_cap" (server-gpu-batch-cap))
                       ("c11_digest" (number->string (spec-policy-active-digest) 16))
                       ("c11_generation" (spec-policy-active-generation)))))
              ("concurrency_policy" (actor-exec-metrics))
              ("memory_envelope"
               (using (e c.memory-envelope :- memory-envelope-desc)
                 (hash ("id" (symbol->string e.id))
                       ("max_unified_mb" e.max-unified-mb)
                       ("soft_pct" e.soft-pct)
                       ("hard_pct" e.hard-pct)
                       ("crit_pct" e.crit-pct)
                       ("probe_interval_ms" e.probe-interval-ms)
                       ("preempt_on_hard" e.preempt-on-hard?)
                       ("rolling_cold_layers" e.rolling-cold-layers))))
              ("hot_swappable_slots" (tunable-slot-names)))))))

(def (runtime-profile-metrics-payload)
  (runtime-profile-health-payload))

(.def (RuntimeProfileTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'runtime-profile-telemetry-collector
  implementation-name: 'still-slab-runtime-profile-swap-collector
  collector-name:      'runtime-profile
  metric-prefix:       "kontinuum_runtime_profile_")

(.defmethod (telemetry-collect (_c (prototype RuntimeProfileTelemetryCollector.)))
  (qualifier policy-append)
  (telemetry-sink-snapshot (atomic-box-ref %runtime-profile-sink-ab (memory-order acquire))))
