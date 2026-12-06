;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage-Ordered SSE-Disconnect Zero-Rollback Algebraic Effect Bridge
;;; (`server/delta-strata-sse-bridge.ss`, ADR-0066 x ADR-0094 x ADR-0099 x REQ-IDWR-36).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines. Bridges:
;;;   1. Client disconnect / SSE socket close -> 1-shot SRFI-226 `abort-effect-k!`
;;;      via `'sse/check-alive` before Stages 2, 3, 4, and 5 (`commit_len = 0`,
;;;      GDN recurrent state `S_0` preserved literally `0-ULP` with zero 60 MiB
;;;      COW rollback copy, skipping `5 - k` downstream compute stages!).
;;;   2. Pre-cached `x_norm` pass-through (`"vocab_x_norm"`) eliminating duplicate
;;;      FP32 RMSNorm recomputation between base sparse LoRA & Episodic-TTT re-score.
;;;   3. OpenAI `"base:a1+a2"` multi-adapter live sparse `Q6_K` execution with
;;;      fail-closed HTTP `403` tenant isolation BEFORE touching any C11 kernel.

(import :clan/poo/object
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu/wave-executor
        :tao3k/kontinuum/runtime/emmu/fp16-kv-executor
        :tao3k/kontinuum/runtime/emmu/int8-i8mm-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/async-overlap-orchestrator
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency-guard/objects
        (only-in :tao3k/kontinuum/csrc/ffi-arena
                 c-kont-hw-ram-mb
                 c-kont-hw-available-ram-bytes
                 c-kont-hw-vm-pressure-level)
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/oopp-effect-handlers
        :tao3k/kontinuum/server/oopp-hybrid-wave-effects)

(export +emmu-effect-select-kv-tier+
        +emmu-effect-migrate-block-tiers+
        +emmu-effect-select-tdp-qos+
        os-avail-pct->emmu-pressure
        hw-memory-sample->emmu-pressure
        sample-live-host-os-vm-pressure
        evaluate-live-ram-adapter-admission
        select-policy-wave-tdp-qos-tier
        make-sse-disconnect-abort-handler
        make-pressure-adaptive-kv-backend-handler
        make-os-vm-pressure-kv-tier-handler
        make-live-host-vm-pressure-kv-tier-handler
        make-tdp-paced-qos-effect-handler
        make-fixed-kv-backend-handler
        make-hysteresis-block-migration-handler
        compute-cached-rmsnorm-f32
        execute-unified-hybrid-oopp-wave/sse-guarded!
        execute-adapted-model-sparse-vocab!)

;; Canonical unified EMMU KV-tiering algebraic effect tags (ADR-0066 x ADR-0081 x ADR-0097):
;; Attention is demoted to a 25% EMMU payload subtype inside the unified OOPP wave graph,
;; so slab tier selection and block hysteresis migration live strictly under `'emmu/*`.
(def +emmu-effect-select-kv-tier+     'emmu/select-kv-tier)
(def +emmu-effect-migrate-block-tiers+ 'emmu/migrate-block-tiers)
(def +emmu-effect-select-tdp-qos+      'emmu/select-tdp-qos)

;; Maps live OS available-memory percentage (`0..100`) to EMMU 4-tier pressure (`0..3`)
;; via upstream `REQ-EMMU-57` `classify-os-pressure-from-avail-pct`:
;;   - `>= 25%` (`'nominal`)           -> 0 (`fp32-batched-super32`)
;;   - `15..24%` (`'warn`)             -> 1 (`fp16-kv-2d-super32`)
;;   - `extreme-pct..14%` (`'critical`)-> 2 (`int8-i8mm-kv-2d-super32`)
;;   - `< extreme-pct` (`'extreme`)    -> 3 (`mixed-q8-q4-kv-2d-super32`, default `extreme-pct = 8`)
(def (os-avail-pct->emmu-pressure (avail-pct : :fixnum)
                                  extreme-pct: (ext-pct 8)) => :fixnum
  (let ((lvl (classify-os-pressure-from-avail-pct avail-pct))
        (ec  (fxmax 0 (fxmin 15 ext-pct))))
    (cond
     ((eq? lvl 'nominal) 0)
     ((eq? lvl 'warn)    1)
     ((fx< avail-pct ec) 3)
     (else               2))))

;; Compute post-RMSNorm FP32 activations ONCE so both base sparse `lm_head` LoRA
;; and on-demand Episodic-TTT re-scoring share the exact same buffer (zero duplicate scan).
(def (compute-cached-rmsnorm-f32 (x-f32 : :f32vector) (wn-f32 : :f32vector)
                                 (B : :fixnum) (K : :fixnum) (eps : :flonum)) => :f32vector
  (let ((out (make-f32vector (fx* B K) 0.0)))
    (let blp ((b 0))
      (when (fx< b B)
        (let* ((base (fx* b K))
               (ss   (let slp ((i 0) (acc 0.0))
                       (if (fx>= i K) acc
                         (let ((v (f32vector-ref x-f32 (fx+ base i))))
                           (slp (fx+ i 1) (fl+ acc (fl* v v)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact K)) eps)))))
          (let olp ((i 0))
            (when (fx< i K)
              (f32vector-set! out (fx+ base i)
                              (fl* (fl* (f32vector-ref x-f32 (fx+ base i)) inv)
                                   (f32vector-ref wn-f32 i)))
              (olp (fx+ i 1)))))
        (blp (fx+ b 1))))
    out))

;; Algebraic effect handler for `'sse/check-alive`.
;; Payload: `(list stage-k stage-label trace-hash)`.
;; When `(client-alive?-fn stage-k)` returns `#f`, immediately aborts via 1-shot
;; `abort-effect-k!`, skipping all `5 - stage-k` remaining stages (`commit_len = 0`)!
(def (make-sse-disconnect-abort-handler client-alive?-fn
                                        abort-count-box: (ab-b #f))
  (cons 'sse/check-alive
        (lambda (payload ek)
          (let ((stage-k (list-ref payload 0))
                (label   (list-ref payload 1))
                (trace   (list-ref payload 2)))
            (if (and (procedure? client-alive?-fn) (not (client-alive?-fn stage-k)))
              (begin
                (when (box? ab-b) (set-box! ab-b (+ (unbox ab-b) 1)))
                (abort-effect-k! ek)
                (hash ("status"            'aborted-sse-disconnect)
                      ("abort_after_stage" stage-k)
                      ("abort_label"       label)
                      ("stages_skipped"    (max 0 (- 5 stage-k)))
                      ("committed_len"     0)
                      ("trace"             trace)))
              (resume-effect-k! ek 'alive))))))

;; Algebraic effect handler for `'emmu/select-kv-tier` (ADR-0081 / 0096 / 0101..0103):
;; Dynamically selects real C11 EMMU Plane-B KV tier from live host memory pressure
;; and co-dispatches `quant-recovery` LoRA deltas whenever KV is compressed (`p >= 1`):
;;   - `pressure = 0` (NOMINAL)  -> `'fp32-batched-super32` (4B/elem, no extra delta)
;;   - `pressure = 1` (WARN)     -> `'fp16-kv-2d-super32` (2B/elem, 2x DRAM cut, ADR-0101)
;;   - `pressure = 2` (CRIT)     -> `'int8-i8mm-kv-2d-super32` (1B/elem, 4x DRAM cut, ADR-0102)
;;   - `pressure >= 3` (EXTREME) -> `'mixed-q8-q4-kv-2d-super32` (Q8 hot + Q4 warm, ADR-0103)
;; Preserves `quant-recovery` when host pressure recovers after an irreversible demotion.
;; Resumes with `(list backend-symbol extra-recovery-delta-ids)`.
(def (%pick-emmu-kv-tier (pressure : :fixnum) (avail : :list)
                         rec-fp16 rec-int8 rec-mq4)
  (cond
   ((and (>= pressure 3) (memq 'mixed-q8-q4-kv-2d-super32 avail))
    (list 'mixed-q8-q4-kv-2d-super32 rec-mq4))
   ((and (>= pressure 2) (memq 'int8-i8mm-kv-2d-super32 avail))
    (list 'int8-i8mm-kv-2d-super32 rec-int8))
   ((and (>= pressure 1) (memq 'fp16-kv-2d-super32 avail))
    (list 'fp16-kv-2d-super32 rec-fp16))
   ((memq 'fp32-batched-super32 avail)
    (list 'fp32-batched-super32 '()))
   (else
    (let ((fallback (car avail)))
      (list fallback
            (cond ((eq? fallback 'mixed-q8-q4-kv-2d-super32) rec-mq4)
                  ((eq? fallback 'int8-i8mm-kv-2d-super32)   rec-int8)
                  ((eq? fallback 'fp16-kv-2d-super32)        rec-fp16)
                  (else '())))))))

(def (make-pressure-adaptive-kv-backend-handler
       recovery-delta-ids-fp16: (rec-fp16 '())
       recovery-delta-ids-int8: (rec-int8 '())
       recovery-delta-ids-mixed-q4: (rec-mq4 '()))
  (cons +emmu-effect-select-kv-tier+
        (lambda (payload ek)
          (let ((pressure (list-ref payload 0))
                (avail    (list-ref payload 1)))
            (resume-effect-k! ek (%pick-emmu-kv-tier pressure avail rec-fp16 rec-int8 rec-mq4))))))

;; Live OS VM pressure oracle bridge (`REQ-EMMU-57` `classify-os-pressure-from-avail-pct`)
;; for `'emmu/select-kv-tier`. `avail-pct-src` may be a 0-arg thunk or fixnum percentage.
(def (make-os-vm-pressure-kv-tier-handler
       avail-pct-src
       extreme-pct: (ext-pct 8)
       recovery-delta-ids-fp16: (rec-fp16 '())
       recovery-delta-ids-int8: (rec-int8 '())
       recovery-delta-ids-mixed-q4: (rec-mq4 '()))
  (cons +emmu-effect-select-kv-tier+
        (lambda (payload ek)
          (let* ((avail     (list-ref payload 1))
                 (avail-pct (if (procedure? avail-pct-src) (avail-pct-src) avail-pct-src))
                 (pressure  (os-avail-pct->emmu-pressure avail-pct extreme-pct: ext-pct)))
            (resume-effect-k! ek (%pick-emmu-kv-tier pressure avail rec-fp16 rec-int8 rec-mq4))))))

;; Conservative join of live OS available-RAM percentage (`host_statistics64` / `/proc/meminfo`)
;; and kernel VM pressure level (`sysctl kern.memorystatus_vm_pressure_level` -> `0..2`).
;;   - Fails CLOSED to pressure `3` (`'extreme`) when `total-mb <= 0` or `avail-bytes < 0`.
;;   - `avail-pct = clamp(floor(avail-bytes * 100 / (total-mb * 1048576)), 0, 100)`.
;;   - Returns `max(os-avail-pct->emmu-pressure(avail-pct), clamp(kernel-vm-lvl, 0, 3))` so
;;     neither reclaimable page lag nor kernel-pressure hysteresis can underestimate pressure.
(def (hw-memory-sample->emmu-pressure (total-mb : :integer)
                                      (avail-bytes : :integer)
                                      (kernel-vm-lvl : :integer)
                                      extreme-pct: (ext-pct 8)) => :fixnum
  (let* ((tot-bytes (* total-mb 1048576))
         (avail-pct (cond
                     ((or (<= total-mb 0) (< avail-bytes 0)) 0)
                     (else (min 100 (quotient (* avail-bytes 100) tot-bytes)))))
         (pct-p     (os-avail-pct->emmu-pressure avail-pct extreme-pct: ext-pct))
         (kern-p    (max 0 (min 3 kernel-vm-lvl))))
    (fxmax pct-p kern-p)))

(def (%emmu-pressure-label (p : :fixnum)) => :symbol
  (cond ((fx<= p 0) 'nominal)
        ((fx= p 1)  'warn)
        ((fx= p 2)  'critical)
        (else       'extreme)))

;; Zero-C live host hardware OS memory & VM pressure probe using existing `csrc/ffi-arena`
;; bindings (`kont_hw_ram_mb`, `kont_hw_available_ram_bytes`, `kont_hw_vm_pressure_level`).
(def (sample-live-host-os-vm-pressure extreme-pct: (ext-pct 8))
  (let* ((tot-mb    (c-kont-hw-ram-mb))
         (avail-b   (c-kont-hw-available-ram-bytes))
         (kern-lvl  (c-kont-hw-vm-pressure-level))
         (tot-b     (* tot-mb 1048576))
         (avail-pct (if (or (<= tot-mb 0) (< avail-b 0))
                      0
                      (min 100 (quotient (* avail-b 100) tot-b))))
         (pct-p     (os-avail-pct->emmu-pressure avail-pct extreme-pct: ext-pct))
         (emmu-p    (hw-memory-sample->emmu-pressure tot-mb avail-b kern-lvl
                                                     extreme-pct: ext-pct)))
    (hash ("total_ram_mb"    tot-mb)
          ("avail_ram_bytes" avail-b)
          ("avail_pct"       avail-pct)
          ("kernel_vm_level" kern-lvl)
          ("pct_pressure"    pct-p)
          ("emmu_pressure"   emmu-p)
          ("pressure_label"  (%emmu-pressure-label emmu-p)))))

;; Live hardware-backed algebraic effect handler for `'emmu/select-kv-tier`.
;; Reads real OS VM telemetry on each wave via `sample-live-host-os-vm-pressure` and
;; optionally reports the telemetry hash to `sample-hook:` (`(lambda (sample-ht) ...)`).
(def (make-live-host-vm-pressure-kv-tier-handler
       extreme-pct: (ext-pct 8)
       recovery-delta-ids-fp16: (rec-fp16 '())
       recovery-delta-ids-int8: (rec-int8 '())
       recovery-delta-ids-mixed-q4: (rec-mq4 '())
       sample-hook: (hook #f))
  (cons +emmu-effect-select-kv-tier+
        (lambda (payload ek)
          (let* ((avail  (list-ref payload 1))
                 (sample (sample-live-host-os-vm-pressure extreme-pct: ext-pct))
                 (p      (hash-get sample "emmu_pressure")))
            (when (procedure? hook) (hook sample))
            (resume-effect-k! ek (%pick-emmu-kv-tier p avail rec-fp16 rec-int8 rec-mq4))))))

;; Multi-session live available-RAM admission gate (`REQ-EMMU-60` `live-available-ram-admit?`)
;; joined with Phase 69's conservative `hw-memory-sample->emmu-pressure` oracle.
;; Maps `emmu_pressure` (`0 -> 'nominal`, `1 -> 'warn`, `2|3 -> 'critical`) and fails closed
;; (`400` on invalid sizes, `503` on critical/extreme pressure or insufficient live headroom).
(def (evaluate-live-ram-adapter-admission (adapter-mib : :integer)
                                          (min-headroom-mib : :integer)
                                          extreme-pct: (ext-pct 8)
                                          sample: (sample-in #f))
  (if (or (<= adapter-mib 0) (<= min-headroom-mib 0))
    (values #f 400 (hash ("admitted" #f)
                         ("error"    "invalid-ram-admission-bounds")))
    (let* ((s         (if (hash-table? sample-in)
                        sample-in
                        (sample-live-host-os-vm-pressure extreme-pct: ext-pct)))
           (avail-b   (or (hash-get s "avail_ram_bytes") 0))
           (avail-mib (if (< avail-b 0) 0 (quotient avail-b 1048576)))
           (emmu-p    (or (hash-get s "emmu_pressure") 3))
           (guard-lvl (cond ((<= emmu-p 0) 'nominal)
                            ((= emmu-p 1)  'warn)
                            (else          'critical)))
           (ok?       (live-available-ram-admit? adapter-mib avail-mib min-headroom-mib guard-lvl))
           (rep       (hash ("admitted"         ok?)
                            ("adapter_mib"      adapter-mib)
                            ("min_headroom_mib" min-headroom-mib)
                            ("live_avail_mib"   avail-mib)
                            ("required_mib"     (+ adapter-mib min-headroom-mib))
                            ("emmu_pressure"    emmu-p)
                            ("guard_level"      guard-lvl)
                            ("avail_pct"        (or (hash-get s "avail_pct") 0)))))
      (if ok?
        (values #t 200 rep)
        (begin
          (hash-put! rep "error"
                     (if (eq? guard-lvl 'critical)
                       "os-pressure-critical-circuit-open"
                       "insufficient-live-available-ram"))
          (values #f 503 rep))))))

;; Power-proportional SoC TDP QoS tier selector (`REQ-EMMU-60` `TdpPowerEnvelopePolicy.`).
;; Validates `.tdp-safe?` fail-closed (`422` on envelope/P-Core reserve violation) and, when
;; `clamp-under-pressure?: #t` and `emmu-pressure >= 2`, demotes `'interactive-performance`
;; to `'utility-paced` so OS VM compressor & desktop UI keep reserved P-Cores free.
(def (select-policy-wave-tdp-qos-tier (cpu-e-core-us : :fixnum)
                                      (gpu-ffn-us : :fixnum)
                                      policy: (pol DesktopEfficiencyTdpPolicy.)
                                      emmu-pressure: (emmu-p 0)
                                      clamp-under-pressure?: (clamp? #t))
  (if (not (.call TdpPowerEnvelopePolicy. .tdp-safe? pol))
    (values #f 422 (hash ("tdp_safe" #f)
                         ("error"    "tdp-power-envelope-violated")))
    (let* ((raw-tier (select-tdp-paced-qos-tier cpu-e-core-us gpu-ffn-us pol))
           (clamped? (and clamp? (>= emmu-p 2) (eq? raw-tier 'interactive-performance)))
           (eff-tier (if clamped? 'utility-paced raw-tier)))
      (values #t 200
              (hash ("tdp_safe"                #t)
                    ("qos_tier"                eff-tier)
                    ("raw_qos_tier"            raw-tier)
                    ("pressure_clamped"        clamped?)
                    ("emmu_pressure"           emmu-p)
                    ("cpu_e_core_us"           cpu-e-core-us)
                    ("gpu_ffn_us"              gpu-ffn-us)
                    ("soc_tdp_mw"              (.@ pol soc-tdp-mw))
                    ("efficiency_cluster_mw"   (.@ pol efficiency-cluster-mw))
                    ("gpu_boost_mw"            (.@ pol gpu-boost-mw))
                    ("p_cores_reserved_for_os" (.@ pol p-cores-reserved-for-os))
                    ("e_core_workers"          (.@ pol e-core-workers)))))))

;; Algebraic effect handler for `'emmu/select-tdp-qos`.
;; Payload: `(list cpu-e-core-us gpu-ffn-us)` or `(list cpu-e-core-us gpu-ffn-us emmu-pressure)`.
;; Resumes with `(values ok? code report-hash)` packed as report hash (`qos_tier` or `error`).
(def (make-tdp-paced-qos-effect-handler
       policy: (pol DesktopEfficiencyTdpPolicy.)
       clamp-under-pressure?: (clamp? #t)
       pressure-src: (p-src #f))
  (cons +emmu-effect-select-tdp-qos+
        (lambda (payload ek)
          (let* ((cus   (list-ref payload 0))
                 (gus   (list-ref payload 1))
                 (ep    (cond
                         ((>= (length payload) 3) (list-ref payload 2))
                         ((procedure? p-src)      (p-src))
                         ((integer? p-src)        p-src)
                         (else (hash-get (sample-live-host-os-vm-pressure) "emmu_pressure")))))
            (let-values (((ok? code rep)
                          (select-policy-wave-tdp-qos-tier
                            cus gus policy: pol emmu-pressure: ep
                            clamp-under-pressure?: clamp?)))
              (hash-put! rep "ok" ok?)
              (hash-put! rep "status" code)
              (resume-effect-k! ek rep))))))

(def (make-fixed-kv-backend-handler (backend : :symbol) (extra-delta-ids : :list := '()))
  (cons +emmu-effect-select-kv-tier+
        (lambda (_payload ek)
          (resume-effect-k! ek (list backend extra-delta-ids)))))

(def (%count-hot-interior (btier : :u8vector) (nkv : :fixnum) (nb : :fixnum)
                          (nsink : :fixnum) (nloc : :fixnum))
  (let kh-lp ((kh 0) (cnt 0))
    (if (fx>= kh nkv)
      cnt
      (let b-lp ((b 0) (c cnt))
        (if (fx>= b nb)
          (kh-lp (fx+ kh 1) c)
          (let* ((anchor? (or (fx< b nsink) (fx>= (fx+ b nloc) nb)))
                 (hot?    (fx= (u8vector-ref btier (fx+ (fx* kh nb) b)) +emmu-kv-tier-q8-hot+)))
            (b-lp (fx+ b 1) (if (and (not anchor?) hot?) (fx+ c 1) c))))))))

;; Algebraic effect handler for `'emmu/migrate-block-tiers` (ADR-0066 x ADR-0081 x ADR-0104):
;; Applies formally proved `decide-emmu-block-tier-migration` hysteresis rules
;; (deadband, cooldown, hot-interior budget, RT-1 sink/local anchor immunity) and
;; invokes real C11 Seqlock `(.call gov .migrate-block-tier! ...)` (`+4` seq commit!).
;; Payload: `(list gov wave-domain probes)` where each probe is
;; `(list kv-head blk attn-mass-bps elapsed-waves)`.
(def (make-hysteresis-block-migration-handler (policy : emmu-tier-hysteresis-policy))
  (cons +emmu-effect-migrate-block-tiers+
        (lambda (payload ek)
          (let* ((gov    (list-ref payload 0))
                 (wdom   (list-ref payload 1))
                 (probes (list-ref payload 2))
                 (nkv    (.@ gov n-kv-heads))
                 (nb     (.@ gov n-blocks))
                 (nsink  (.@ gov n-sink))
                 (nloc   (.@ gov n-local))
                 (slab   (.call gov .active-slab))
                 (btier  (and slab (hash-get slab "blk_tier_u8")))
                 (prom   0) (offl 0) (noop 0) (rej 0))
            (when (and (eq? (.call gov .active-tier) 'mixed-q4) (u8vector? btier))
              (let ((hot-int (%count-hot-interior btier nkv nb nsink nloc)))
                (for-each
                  (lambda (pr)
                    (let* ((kh   (list-ref pr 0))
                           (blk  (list-ref pr 1))
                           (mass (list-ref pr 2))
                           (elap (list-ref pr 3)))
                      (if (or (fx< kh 0) (fx>= kh nkv) (fx< blk 0) (fx>= blk nb))
                        (set! noop (fx+ noop 1))
                        (let* ((cur (u8vector-ref btier (fx+ (fx* kh nb) blk)))
                               (act (decide-emmu-block-tier-migration
                                      policy cur blk nb nsink nloc mass elap hot-int)))
                          (cond
                           ((eq? act 'promote-q8)
                            (let-values (((ok? _r _s)
                                          (.call gov .migrate-block-tier! kh blk wdom +emmu-kv-tier-q8-hot+)))
                              (if ok?
                                (begin (set! prom (fx+ prom 1)) (set! hot-int (fx+ hot-int 1)))
                                (set! rej (fx+ rej 1)))))
                           ((eq? act 'offload-q4)
                            (let-values (((ok? _r _s)
                                          (.call gov .migrate-block-tier! kh blk wdom +emmu-kv-tier-q4-warm+)))
                              (if ok?
                                (begin (set! offl (fx+ offl 1)) (set! hot-int (fxmax 0 (fx- hot-int 1))))
                                (set! rej (fx+ rej 1)))))
                           (else
                            (set! noop (fx+ noop 1))))))))
                  probes)))
            (let ((sn (.call gov .telemetry-snapshot)))
              (resume-effect-k!
                ek
                (hash ("promoted" prom) ("offloaded" offl) ("noop" noop) ("rejected" rej)
                      ("hot_blocks"  (hash-get sn "hot_blocks"))
                      ("warm_blocks" (hash-get sn "warm_blocks"))
                      ("seqlock_migrations_total" (hash-get sn "seqlock_migrations_total")))))))))

(def (%available-kv-backends cfg)
  (let ((gov (hash-get cfg "kv_slab_governor"))
        (acc '()))
    (when (hash-get cfg "attn_mixed_q4_plan") (set! acc (cons 'mixed-q8-q4-kv-2d-super32 acc)))
    (when (hash-get cfg "attn_int8_plan")     (set! acc (cons 'int8-i8mm-kv-2d-super32 acc)))
    (when (hash-get cfg "attn_fp16_plan")     (set! acc (cons 'fp16-kv-2d-super32 acc)))
    (when (hash-get cfg "attn_plan")          (set! acc (cons 'fp32-batched-super32 acc)))
    (let ((configured (reverse acc)))
      (if (not gov)
        configured
        ;; Filter strictly to monotone-reachable tiers (never advertise illegal upward promotion!).
        (let ((reach (.call gov .reachable-backends)))
          (let lp ((xs configured) (out '()))
            (cond ((null? xs) (reverse out))
                  ((memq (car xs) reach) (lp (cdr xs) (cons (car xs) out)))
                  (else (lp (cdr xs) out)))))))))

(def (%batch-epistemic-summary (logits : :f32vector) (cand-ids : :u32vector)
                               (B : :fixnum) (C : :fixnum))
  (let lp ((b 0) (max-em 0) (min-mg 1.0e38))
    (if (fx>= b B)
      (hash ("max_entropy_milli" max-em)
            ("min_margin"        (if (fx> B 0) min-mg 0.0)))
      (let ((st (compute-candidate-epistemic-stats logits cand-ids C b)))
        (lp (fx+ b 1)
            (max max-em (hash-get st "entropy_milli"))
            (flmin min-mg (hash-get st "margin")))))))

;; 5-Stage SSE-Guarded Unified Hybrid OOPP Wave (policy-blind SRFI-226 body!):
;;   Stage 1: Real C11 Chunked-WY GDN readonly draft eval (`S_0` immutable)
;;     -> perform! `'sse/check-alive` (1 'after-gdn-eval)   [skips 4 stages]
;;   Stage 2: Real C11 Batched EMMU Super32 sparse attention + `o_proj` PEFT LoRA
;;     -> perform! `'sse/check-alive` (2 'after-super32)    [skips 3 stages]
;;   Stage 3: OOPP-3 ExFold routing + real C11 `Q4_K_M` I8MM FFN + `gate_proj` LoRA
;;     -> perform! `'sse/check-alive` (3 'after-q4k-ffn)    [skips 2 stages]
;;   Stage 4: Real C11 fused `RMSNorm->Q8_0` + sparse `Q6_K` vocab + cached `x_norm` LoRA
;;     -> Epistemic vocab epilogue (may abort or escalate Episodic-TTT reusing `x_norm`!)
;;     -> perform! `'sse/check-alive` (4 'before-gdn-commit) [skips 1 stage]
;;   Stage 5: `'gdn/commit-decision` -> `execute-gdn-wy-commit-prefix-smp!` (`0..T`)
(def (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)
  (let* ((pool        (hash-get cfg "slab_pool"))
         (dtag        (hash-get cfg "domain_tag"))
         (gdn-plan    (hash-get cfg "gdn_plan"))
         (gdn-s       (hash-get cfg "gdn_s"))
         (gdn-q       (hash-get cfg "gdn_q"))
         (gdn-k       (hash-get cfg "gdn_k"))
         (gdn-v       (hash-get cfg "gdn_v"))
         (gdn-a       (hash-get cfg "gdn_alpha"))
         (gdn-b       (hash-get cfg "gdn_beta"))
         (gdn-delta   (hash-get cfg "gdn_delta"))
         (gdn-out     (hash-get cfg "gdn_out"))
         (prop-commit (hash-get cfg "proposed_commit_len"))
         (attn-plan   (hash-get cfg "attn_plan"))
         (attn-q      (hash-get cfg "attn_q"))
         (attn-k      (hash-get cfg "attn_k"))
         (attn-v      (hash-get cfg "attn_v"))
         (attn-rdoms  (hash-get cfg "attn_rdoms"))
         (attn-kept   (hash-get cfg "attn_kept"))
         (attn-vis    (hash-get cfg "attn_vis"))
         (attn-out    (hash-get cfg "attn_out"))
         (oproj-ids   (or (hash-get cfg "oproj_delta_ids") '()))
         (moe-probes  (or (hash-get cfg "moe_probes") '()))
         (ffn-plan    (hash-get cfg "ffn_plan"))
         (ffn-x       (hash-get cfg "ffn_x"))
         (ffn-wq4k    (hash-get cfg "ffn_wq4k"))
         (ffn-out     (hash-get cfg "ffn_out"))
         (ffn-mode    (or (hash-get cfg "ffn_mode") 0))
         (ffn-ids     (or (hash-get cfg "ffn_delta_ids") '()))
         (voc-plan    (hash-get cfg "vocab_plan"))
         (voc-x       (hash-get cfg "vocab_x"))
         (voc-wn      (hash-get cfg "vocab_wn"))
         (voc-eps     (or (hash-get cfg "vocab_eps") 1.0e-6))
         (voc-xnorm-in (hash-get cfg "vocab_x_norm"))
         (voc-pre     (hash-get cfg "vocab_prepack"))
         (voc-wq6k    (hash-get cfg "vocab_wq6k"))
         (voc-cands   (hash-get cfg "vocab_cands"))
         (voc-out     (hash-get cfg "vocab_out"))
         (voc-mode    (or (hash-get cfg "vocab_mode") -1))
         (voc-ids     (or (hash-get cfg "vocab_delta_ids") '()))
         (bcalls-b    (hash-get cfg "vocab_base_calls_box"))
         (B-attn      (cond
                        (attn-plan (emmu-batched-super32-plan-batch-size attn-plan))
                        ((hash-get cfg "attn_fp16_plan")
                         (emmu-fp16-kv-2d-plan-batch-size (hash-get cfg "attn_fp16_plan")))
                        ((hash-get cfg "attn_int8_plan")
                         (emmu-int8-i8mm-kv-2d-plan-batch-size (hash-get cfg "attn_int8_plan")))
                        (else
                         (emmu-mixed-kv-2d-plan-batch-size (hash-get cfg "attn_mixed_q4_plan")))))
         (kv-eff?     (hash-get cfg "kv_backend_select?"))
         (host-press  (or (hash-get cfg "host_pressure") 0))
         (B-ffn       (fused-ffn-wave-plan-batch ffn-plan))
         (B-voc       (vocab-wave-plan-batch voc-plan))
         (K-voc       (vocab-wave-plan-hidden-dim voc-plan))
         (C-voc       (vocab-wave-plan-cand-count voc-plan))
         (trace       (let ((h (make-hash-table)))
                        (hash-put! h "gdn_eval_ran" #f)
                        (hash-put! h "super32_ran" #f)
                        (hash-put! h "ffn_ran" #f)
                        (hash-put! h "vocab_ran" #f)
                        (hash-put! h "gdn_commit_ran" #f)
                        (hash-put! h "xnorm_computed_count" 0)
                        h)))
    ;; Stage 1: Readonly GDN WY speculative draft evaluation (`S_0` untouched!)
    (execute-gdn-wy-eval-smp! gdn-plan gdn-s gdn-q gdn-k gdn-v gdn-a gdn-b gdn-delta gdn-out pool)
    (hash-put! trace "gdn_eval_ran" #t)
    (perform! 'sse/check-alive (list 1 'after-gdn-eval trace))

    ;; Stage 2: Quad-tier EMMU Super32 sequence-mixing slab (FP32 / FP16 ADR-0101 /
    ;; Q8_0 INT8 I8MM ADR-0102 / mixed Q8+Q4 ADR-0103) selected via `'emmu/select-kv-tier`
    ;; + `o_proj` LoRA inside the unified OOPP hybrid wave.
    ;; When `"kv_slab_governor"` is supplied, lazily demotes the single active slab
    ;; on demand (zero triple-residency bloat!) and retires the prior slab via GPU QSBR.
    (let* ((gov      (hash-get cfg "kv_slab_governor"))
           (wepoch   (or (hash-get cfg "wave_epoch") 1))
           (sel      (if kv-eff?
                       (perform! +emmu-effect-select-kv-tier+
                                 (list host-press (%available-kv-backends cfg)))
                       (list (if gov (slab-tier->attn-backend (.call gov .active-tier)) 'fp32-batched-super32)
                             '())))
           (backend  (car sel))
           (rec-ids  (cadr sel))
           (dem-stat 'direct-raw-slab)
           (gov-snap #f)
           (_gov-ok  (when gov
                       (let ((tgt (attn-backend->slab-tier backend)))
                         (unless tgt
                           (error "execute-unified-hybrid-oopp-wave/sse-guarded!: unknown backend" backend))
                         (let-values (((dok? drsn dsnap) (.call gov .demote-to! tgt wepoch)))
                           (unless dok?
                             (error "execute-unified-hybrid-oopp-wave/sse-guarded!: KV slab demotion rejected"
                                    tgt drsn))
                           (set! dem-stat drsn)
                           (set! gov-snap dsnap)))))
           (gov-slab (and gov (.call gov .active-slab)))
           (gov-pa   (and gov (.call gov .plane-a-bounds)))
           (all-oids (append oproj-ids rec-ids))
           (kmin-use (or (and gov-pa (hash-get gov-pa "k_min_u16")) (hash-get cfg "attn_k_min_u16")))
           (kmax-use (or (and gov-pa (hash-get gov-pa "k_max_u16")) (hash-get cfg "attn_k_max_u16")))
           (bdom-use (or (and gov-pa (hash-get gov-pa "blk_dom_u32")) (hash-get cfg "attn_blk_dom_u32")))
           (bseq-use (or (and gov-pa (hash-get gov-pa "blk_seq_u32")) (hash-get cfg "attn_blk_seq_u32")))
           (mix-epilogue
             (cond
              ((eq? backend 'mixed-q8-q4-kv-2d-super32)
               (let ((pmq   (hash-get cfg "attn_mixed_q4_plan"))
                     (kout  (hash-get cfg "attn_kept_out"))
                     (btier (if gov-slab (hash-get gov-slab "blk_tier_u8") (hash-get cfg "attn_blk_tier_u8")))
                     (k8    (if gov-slab (hash-get gov-slab "k8_u8")       (hash-get cfg "attn_k_slab_u8")))
                     (k8s   (if gov-slab (hash-get gov-slab "k8_scales")   (hash-get cfg "attn_k_scales_f32")))
                     (v8    (if gov-slab (hash-get gov-slab "v8_u8")       (hash-get cfg "attn_v_slab_u8")))
                     (v8s   (if gov-slab (hash-get gov-slab "v8_scales")   (hash-get cfg "attn_v_scales_f32")))
                     (k4    (if gov-slab (hash-get gov-slab "k4_u8")       (hash-get cfg "attn_k4_slab_u8")))
                     (k4s   (if gov-slab (hash-get gov-slab "k4_scales")   (hash-get cfg "attn_k4_scales_f32")))
                     (v4    (if gov-slab (hash-get gov-slab "v4_u8")       (hash-get cfg "attn_v4_slab_u8")))
                     (v4s   (if gov-slab (hash-get gov-slab "v4_scales")   (hash-get cfg "attn_v4_scales_f32"))))
                 (execute-emmu-mixed-kv-2d-smp!
                   pmq attn-q kmin-use kmax-use bdom-use bseq-use btier
                   k8 k8s v8 v8s k4 k4s v4 v4s attn-rdoms attn-out kout pool)
                 (let ((live-hot  (if gov-snap (hash-get gov-snap "hot_blocks")
                                      (emmu-mixed-kv-2d-plan-hot-blocks pmq)))
                       (live-warm (if gov-snap (hash-get gov-snap "warm_blocks")
                                      (emmu-mixed-kv-2d-plan-warm-blocks pmq)))
                       (live-kvb  (if gov-snap (quotient (hash-get gov-snap "active_payload_bytes") 2)
                                      (emmu-mixed-kv-2d-plan-plane-b-mixed-bytes pmq))))
                   (hash ("backend" 'mixed-q8-q4-kv-2d-super32)
                         ("n_blocks" (emmu-mixed-kv-2d-plan-n-blocks pmq))
                         ("hot_blocks" live-hot)
                         ("warm_blocks" live-warm)
                         ("kv_bytes" live-kvb)
                         ("fp32_bytes" (emmu-mixed-kv-2d-plan-plane-b-fp32-bytes pmq))
                         ("compound_saving_milli" 875)
                         ("quant_recovery_applied" (pair? rec-ids))))))
              ((eq? backend 'fp16-kv-2d-super32)
               (let ((p16  (hash-get cfg "attn_fp16_plan"))
                     (kout (hash-get cfg "attn_kept_out"))
                     (ks16 (if gov-slab (hash-get gov-slab "k_u16") (hash-get cfg "attn_k_slab_u16")))
                     (vs16 (if gov-slab (hash-get gov-slab "v_u16") (hash-get cfg "attn_v_slab_u16"))))
                 (execute-emmu-fp16-kv-2d-smp!
                   p16 attn-q kmin-use kmax-use bdom-use bseq-use
                   ks16 vs16 attn-rdoms attn-out kout pool)
                 (hash ("backend" 'fp16-kv-2d-super32)
                       ("n_blocks" (emmu-fp16-kv-2d-plan-n-blocks p16))
                       ("kv_bytes" (emmu-fp16-kv-2d-plan-plane-b-fp16-bytes p16))
                       ("fp32_bytes" (emmu-fp16-kv-2d-plan-plane-b-fp32-bytes p16))
                       ("compound_saving_milli" 500)
                       ("quant_recovery_applied" (pair? rec-ids)))))
              ((eq? backend 'int8-i8mm-kv-2d-super32)
               (let ((pi8  (hash-get cfg "attn_int8_plan"))
                     (kout (hash-get cfg "attn_kept_out"))
                     (ki8  (if gov-slab (hash-get gov-slab "k_u8") (hash-get cfg "attn_k_slab_u8")))
                     (ksc  (if gov-slab (hash-get gov-slab "k_scales") (hash-get cfg "attn_k_scales_f32")))
                     (vi8  (if gov-slab (hash-get gov-slab "v_u8") (hash-get cfg "attn_v_slab_u8")))
                     (vsc  (if gov-slab (hash-get gov-slab "v_scales") (hash-get cfg "attn_v_scales_f32"))))
                 (execute-emmu-int8-i8mm-kv-2d-smp!
                   pi8 attn-q kmin-use kmax-use bdom-use bseq-use
                   ki8 ksc vi8 vsc attn-rdoms attn-out kout pool)
                 (hash ("backend" 'int8-i8mm-kv-2d-super32)
                       ("n_blocks" (emmu-int8-i8mm-kv-2d-plan-n-blocks pi8))
                       ("kv_bytes" (emmu-int8-i8mm-kv-2d-plan-plane-b-int8-bytes pi8))
                       ("fp32_bytes" (emmu-int8-i8mm-kv-2d-plan-plane-b-fp32-bytes pi8))
                       ("compound_saving_milli" 750)
                       ("quant_recovery_applied" (pair? rec-ids)))))
              (else
               (let ((ak (if gov-slab (hash-get gov-slab "k_f32") attn-k))
                     (av (if gov-slab (hash-get gov-slab "v_f32") attn-v)))
                 (execute-emmu-super32-batched-attn-smp!
                   attn-plan attn-q ak av attn-rdoms attn-kept attn-vis attn-out pool)
                 (let ((f32b (* (emmu-batched-super32-plan-n-kv-heads attn-plan)
                                (emmu-batched-super32-plan-n-blocks attn-plan)
                                (emmu-batched-super32-plan-blk-tokens attn-plan)
                                (emmu-batched-super32-plan-head-dim attn-plan)
                                4)))
                   (hash ("backend" 'fp32-batched-super32)
                         ("n_blocks" (emmu-batched-super32-plan-n-blocks attn-plan))
                         ("n_kept"   (emmu-batched-super32-plan-n-kept attn-plan))
                         ("kv_bytes" f32b)
                         ("fp32_bytes" f32b)
                         ("compound_saving_milli" (emmu-batched-super32-plan-compound-saving-milli attn-plan))
                         ("quant_recovery_applied" (pair? rec-ids)))))))))
      (when gov-snap
        (hash-put! mix-epilogue "demotion_status" dem-stat)
        (hash-put! mix-epilogue "active_slabs" (hash-get gov-snap "active_slabs"))
        (hash-put! mix-epilogue "retired_slabs" (hash-get gov-snap "retired_slabs"))
        (hash-put! mix-epilogue "resident_bytes" (hash-get gov-snap "resident_bytes"))
        (hash-put! mix-epilogue "retired_bytes" (hash-get gov-snap "retired_bytes"))
        (hash-put! mix-epilogue "triple_residency_bytes" (hash-get gov-snap "triple_residency_bytes"))
        (hash-put! trace "demotion_status" dem-stat)
        (hash-put! trace "resident_bytes" (hash-get gov-snap "resident_bytes"))
        (hash-put! trace "backing_buffer_bytes" (hash-get gov-snap "backing_buffer_bytes"))
        (hash-put! trace "active_payload_bytes" (hash-get gov-snap "active_payload_bytes"))
        (hash-put! trace "retired_slabs" (hash-get gov-snap "retired_slabs")))
      (when (pair? all-oids)
        (let ((ds (perform! 'resolve-delta-strata (list dtag all-oids))))
          (apply-composed-deltas-batch-f32! ds attn-q attn-out B-attn)))
      (let ((mig-probes (hash-get cfg "block_migration_probes")))
        (when (and gov (eq? (.call gov .active-tier) 'mixed-q4) (pair? mig-probes))
          (let ((msum (perform! +emmu-effect-migrate-block-tiers+ (list gov dtag mig-probes))))
            (hash-put! mix-epilogue "block_migrations" msum)
            (hash-put! trace "block_migrations" msum))))
      (hash-put! trace "super32_ran" #t)
      (hash-put! trace "attn_backend" backend)
      (hash-put! trace "attn_kv_bytes" (hash-get mix-epilogue "kv_bytes"))
      (hash-put! trace "quant_recovery_applied" (pair? rec-ids))
      (perform! 'epistemic/attention-epilogue mix-epilogue)
      (perform! 'sse/check-alive (list 2 'after-super32 trace)))

    ;; Stage 3: OOPP-3 MoE ExFold + real C11 Q4_K_M I8MM FFN + `gate_proj` PEFT LoRA
    (let ((moe-routes (map (lambda (p) (perform! 'cold-expert-miss p)) moe-probes))
          (ffn-specs  (let lp ((b 0) (acc '()))
                        (if (fx>= b B-ffn) (reverse acc)
                          (lp (fx+ b 1) (cons (cons dtag ffn-ids) acc))))))
      (execute-q4k-gemm-with-delta-effects! ffn-plan ffn-x ffn-wq4k ffn-out pool ffn-specs ffn-mode)
      (hash-put! trace "ffn_ran" #t)
      (perform! 'sse/check-alive (list 3 'after-q4k-ffn trace))

      ;; Stage 4: Fused RMSNorm->Q8_0 + sparse Q6_K vocab + single cached `x_norm`
      (execute-rmsnorm-to-q8-smp! voc-x voc-wn B-voc K-voc voc-eps voc-pre pool
                                  (vocab-wave-plan-workers voc-plan))
      (execute-vocab-sparse-rows-smp! voc-plan voc-pre voc-wq6k voc-cands voc-out pool voc-mode)
      (when (box? bcalls-b) (set-box! bcalls-b (+ (unbox bcalls-b) 1)))
      (let ((xnorm-cache voc-xnorm-in))
        (def (get-xnorm!)
          (unless xnorm-cache
            (set! xnorm-cache (compute-cached-rmsnorm-f32 voc-x voc-wn B-voc K-voc voc-eps))
            (hash-put! trace "xnorm_computed_count" (+ (hash-get trace "xnorm_computed_count") 1)))
          xnorm-cache)
        (when (pair? voc-ids)
          (let ((ds (perform! 'resolve-delta-strata (list dtag voc-ids))))
            (apply-composed-sparse-vocab-deltas-batch-f32! ds (get-xnorm!) voc-cands C-voc voc-out B-voc)))
        (hash-put! trace "vocab_ran" #t)
        (let* ((epi0   (%batch-epistemic-summary voc-out voc-cands B-voc C-voc))
               (action (perform! 'epistemic/vocab-epilogue epi0))
               (ttt?   #f)
               (epi1
                 (if (eq? action 'escalate-ttt)
                   (let* ((esc   (perform! 'epistemic/ttt-escalate (list dtag epi0)))
                          (tdtag (car esc))
                          (tids  (cadr esc)))
                     (when (pair? tids)
                       (let ((tds (perform! 'resolve-delta-strata (list tdtag tids))))
                         (apply-composed-sparse-vocab-deltas-batch-f32!
                           tds (get-xnorm!) voc-cands C-voc voc-out B-voc)
                         (set! ttt? #t)))
                     (%batch-epistemic-summary voc-out voc-cands B-voc C-voc))
                   epi0)))
          ;; Final SSE guard right BEFORE mutating GDN recurrent state `S_0`!
          (perform! 'sse/check-alive (list 4 'before-gdn-commit trace))
          ;; Stage 5: Commit exact accepted prefix into `gdn-s`
          (let* ((T      (gdn-chunk-wave-plan-chunk-len gdn-plan))
                 (commit (perform! 'gdn/commit-decision (list T prop-commit epi1))))
            (execute-gdn-wy-commit-prefix-smp! gdn-plan gdn-s gdn-k gdn-delta gdn-a commit pool)
            (hash-put! trace "gdn_commit_ran" #t)
            (hash ("status"           'committed)
                  ("committed_len"    commit)
                  ("stages_skipped"   0)
                  ("ttt_escalated"    ttt?)
                  ("moe_routes"       moe-routes)
                  ("initial_epilogue" epi0)
                  ("final_epilogue"   epi1)
                  ("trace"            trace))))))))

;; Execute OpenAI `model: "base:a1+a2"` sparse `Q6_K` vocab-head through the REST
;; control plane. Fails closed with HTTP `403` BEFORE invoking any C11 kernel if
;; ANY adapter belongs to another tenant!
(def (execute-adapted-model-sparse-vocab! cp (model-spec : :string) (req-domain : :integer)
                                          (plan : vocab-wave-plan)
                                          (x-f32 : :f32vector) (wn-f32 : :f32vector)
                                          (eps : :flonum) (prepack-u8 : :u8vector)
                                          (w-q6k-u8 : :u8vector) (cand-ids : :u32vector)
                                          (out-cand-f32 : :f32vector) (slab-pool : worker-slab-pool)
                                          (override-mode : :fixnum := -1)
                                          base-calls-box: (bcalls-b #f))
  (let-values (((ok? code base-or-rsn dids)
                (.call cp .resolve-model-deltas model-spec req-domain -1 'lm_head)))
    (if (not ok?)
      (values code base-or-rsn #f)
      (let* ((B   (vocab-wave-plan-batch plan))
             (rs  (let lp ((b 0) (acc '()))
                    (if (fx>= b B) (reverse acc) (lp (fx+ b 1) (cons (cons req-domain dids) acc)))))
             (hdl (list (make-delta-strata-resolver-handler (.call cp .registry)))))
        (with-oopp-effect-policy hdl
          (lambda ()
            (execute-sparse-q6k-vocab-with-delta-effects!
              plan x-f32 wn-f32 eps prepack-u8 w-q6k-u8 cand-ids out-cand-f32 slab-pool rs
              override-mode base-calls-box: bcalls-b)))
        (values 200 base-or-rsn dids)))))
