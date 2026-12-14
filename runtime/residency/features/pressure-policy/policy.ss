;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Host OS VM Pressure, Process-RSS Self-OOM Budget, TDP QoS Pacing &
;;; Darwin Adaptive Zero-Copy MoE Mode Policies (`runtime/residency/features/pressure-policy/policy.ss`).
;;;
;;; Extracted from `server/delta-strata/sse-bridge.ss` to keep every Plane-3 module
;;; concise and focused (`< 800L`), while adding two upstream Zero-C bridges:
;;;   1. `architectural contract` (`csrc/ffi-platform.ss` `proc_pidinfo` / `hw.memsize`):
;;;      `sample-process-rss-oom-budget` & dual-gate `evaluate-adapter-oom-rss-admission`
;;;      joining host available-RAM/VM-pressure admission with self-process RSS ceilings.
;;;   2. `formal contract` adaptive zero-copy direct-file MoE mode selection:
;;;      `select-zerocopy-moe-pressure-mode` + `+emmu-effect-select-zerocopy-mode+`
;;;      (`'emmu/select-zerocopy-mode`) enforcing unload-before-load (`active_big <= 1`).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; re-exported by `delta-strata-sse-bridge.ss`.

(import :std/interface
        :clan/poo/object
        :tao3k/kontinuum/runtime/substrate-bridge/residency-headroom
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
                 host-hw-ram-mb
                 host-hw-available-ram-bytes
                 host-hw-vm-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-process-rss-bytes)
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export +emmu-effect-select-kv-tier+
        +emmu-effect-migrate-block-tiers+
        +emmu-effect-select-tdp-qos+
        +emmu-effect-select-zerocopy-mode+
        +zc-mode-micro-stream+
        +zc-mode-full-file-1cb+
        +zc-mode-async-micro-ring+
        os-avail-pct->emmu-pressure
        hw-memory-sample->emmu-pressure
        sample-live-host-os-vm-pressure
        sample-process-rss-oom-budget
        evaluate-live-ram-adapter-admission
        evaluate-adapter-oom-rss-admission
        select-policy-wave-tdp-qos-tier
        select-zerocopy-moe-pressure-mode
        make-pressure-adaptive-kv-backend-handler
        make-os-vm-pressure-kv-tier-handler
        make-live-host-vm-pressure-kv-tier-handler
        make-tdp-paced-qos-effect-handler
        make-zerocopy-moe-pressure-effect-handler
        make-fixed-kv-backend-handler
        (struct-out runtime-pressure-policy-adapter)
        make-pressure-policy-iface)

;; Canonical unified EMMU algebraic effect tags (architectural contract x architectural contract x architectural contract):
;; Attention is demoted to a 25% EMMU payload subtype inside the unified OOPP wave graph,
;; so slab tier selection, migration, TDP QoS, and zero-copy mode live under `'emmu/*`.
(def +emmu-effect-select-kv-tier+      'emmu/select-kv-tier)
(def +emmu-effect-migrate-block-tiers+ 'emmu/migrate-block-tiers)
(def +emmu-effect-select-tdp-qos+       'emmu/select-tdp-qos)
(def +emmu-effect-select-zerocopy-mode+ 'emmu/select-zerocopy-mode)

;; `formal contract` zero-copy direct-file Metal 3 AMX MoE mode tags.
(def +zc-mode-micro-stream+     0)
(def +zc-mode-full-file-1cb+    1)
(def +zc-mode-async-micro-ring+ 2)

(def +mib-bytes+ 1048576)

;; Maps live OS available-memory percentage (`0..100`) to EMMU 4-tier pressure (`0..3`)
;; via upstream `formal contract` `classify-os-pressure-from-avail-pct`:
;;   - `>= 25%` (`'nominal`)            -> 0 (`fp32-batched-super32`)
;;   - `15..24%` (`'warn`)              -> 1 (`fp16-kv-2d-super32`)
;;   - `extreme-pct..14%` (`'critical`) -> 2 (`int8-i8mm-kv-2d-super32`)
;;   - `< extreme-pct` (`'extreme`)     -> 3 (`mixed-q8-q4-kv-2d-super32`, default `extreme-pct = 8`)
(def (os-avail-pct->emmu-pressure (avail-pct : :fixnum)
                                  extreme-pct: (ext-pct 8)) => :fixnum
  (let ((lvl (classify-os-pressure-from-avail-pct avail-pct))
        (ec  (fxmax 0 (fxmin 15 ext-pct))))
    (cond
     ((eq? lvl 'nominal) 0)
     ((eq? lvl 'warn)    1)
     ((fx< avail-pct ec) 3)
     (else               2))))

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

;; Algebraic effect handler for `'emmu/select-kv-tier` (architectural contract / 0096 / 0101..0103).
(def (make-pressure-adaptive-kv-backend-handler
       recovery-delta-ids-fp16: (rec-fp16 '())
       recovery-delta-ids-int8: (rec-int8 '())
       recovery-delta-ids-mixed-q4: (rec-mq4 '()))
  (cons +emmu-effect-select-kv-tier+
        (lambda (payload ek)
          (let ((pressure (list-ref payload 0))
                (avail    (list-ref payload 1)))
            (resume-effect-k! ek (%pick-emmu-kv-tier pressure avail rec-fp16 rec-int8 rec-mq4))))))

;; Live OS VM pressure oracle bridge (`formal contract` `classify-os-pressure-from-avail-pct`).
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
;; Fails CLOSED to pressure `3` (`'extreme`) when `total-mb <= 0` or `avail-bytes < 0`.
(def (hw-memory-sample->emmu-pressure (total-mb : :integer)
                                      (avail-bytes : :integer)
                                      (kernel-vm-lvl : :integer)
                                      extreme-pct: (ext-pct 8)) => :fixnum
  (let* ((tot-bytes (* total-mb +mib-bytes+))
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

;; Zero-C live host hardware OS memory & VM pressure probe via `csrc/ffi-arena`.
(def (sample-live-host-os-vm-pressure extreme-pct: (ext-pct 8))
  (let* ((tot-mb    (host-hw-ram-mb))
         (avail-b   (host-hw-available-ram-bytes))
         (kern-lvl  (host-hw-vm-pressure-level))
         (tot-b     (* tot-mb +mib-bytes+))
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

;; Zero-C, zero-fork native process RSS & host RAM budget probe (`architectural contract`).
;; Uses `proc_pidinfo` (Darwin) / `/proc/<pid>/statm` (Linux) via `csrc/ffi-platform`.
;; Optional `rss-bytes:` / `host-total-bytes:` allow deterministic unit/adversarial injection.
(def (sample-process-rss-oom-budget pid: (pid-in #f)
                                    rss-limit-pct: (lim-pct 75)
                                    rss-bytes: (rss-in #f)
                                    host-total-bytes: (tot-in #f))
  (let* ((pid   (if (integer? pid-in) pid-in (host-process-current-pid)))
         (pct   (max 0 (min 100 lim-pct)))
         (rss-b (if (integer? rss-in)
                  rss-in
                  (if (> pid 0) (host-os-process-rss-bytes pid) 0)))
         (tot-b (if (integer? tot-in)
                  tot-in
                  (* (host-hw-ram-mb) +mib-bytes+)))
         (lim-b (if (> tot-b 0) (quotient (* tot-b pct) 100) 0))
         (head  (max 0 (- lim-b (max 0 rss-b))))
         (rpct  (if (and (> tot-b 0) (>= rss-b 0))
                  (min 100 (quotient (* rss-b 100) tot-b))
                  100)))
    (hash ("pid"              pid)
          ("rss_bytes"        rss-b)
          ("rss_mib"          (if (< rss-b 0) 0 (quotient rss-b +mib-bytes+)))
          ("host_total_bytes" tot-b)
          ("host_total_mib"   (if (<= tot-b 0) 0 (quotient tot-b +mib-bytes+)))
          ("rss_limit_pct"    pct)
          ("rss_limit_bytes"  lim-b)
          ("rss_pct"          rpct)
          ("headroom_bytes"   head)
          ("headroom_mib"     (quotient head +mib-bytes+)))))

;; Live hardware-backed algebraic effect handler for `'emmu/select-kv-tier`.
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

;; Multi-session live available-RAM admission gate (`formal contract` `live-available-ram-admit?`)
;; joined with conservative `hw-memory-sample->emmu-pressure`.
;; Fails closed (`400` on invalid bounds, `503` on critical/extreme pressure or low headroom).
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
           (avail-mib (if (< avail-b 0) 0 (quotient avail-b +mib-bytes+)))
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

;; Dual-gate adapter OOM admission (`formal contract` host RAM + `architectural contract` self-process RSS cap):
;; Admits IFF BOTH:
;;   1. Host-wide `evaluate-live-ram-adapter-admission` returns `#t` (pressure < 2 and
;;      `live_avail_mib >= adapter_mib + min_headroom_mib`), AND
;;   2. Process-local `rss_bytes >= 0`, `host_total_bytes > 0`, and
;;      `rss_bytes + adapter_mib * 1 MiB <= floor(host_total_bytes * rss_limit_pct / 100)`.
;; Fails closed: `400` on invalid sizes or `rss-limit-pct` outside `[1, 95]`; `503` on OOM/RSS cap.
(def (evaluate-adapter-oom-rss-admission (adapter-mib : :integer)
                                         (min-headroom-mib : :integer)
                                         rss-limit-pct: (lim-pct 75)
                                         extreme-pct: (ext-pct 8)
                                         pid: (pid-in #f)
                                         sample: (sample-in #f)
                                         rss-bytes: (rss-in #f)
                                         host-total-bytes: (tot-in #f))
  (if (or (<= adapter-mib 0) (<= min-headroom-mib 0)
          (not (integer? lim-pct)) (< lim-pct 1) (> lim-pct 95))
    (values #f 400 (hash ("admitted" #f)
                         ("error"    "invalid-oom-rss-admission-bounds")))
    (let-values (((hok? hcode hrep)
                  (evaluate-live-ram-adapter-admission
                    adapter-mib min-headroom-mib
                    extreme-pct: ext-pct sample: sample-in)))
      (let* ((rsamp (sample-process-rss-oom-budget
                      pid: pid-in rss-limit-pct: lim-pct
                      rss-bytes: rss-in host-total-bytes: tot-in))
             (rss-b (hash-get rsamp "rss_bytes"))
             (tot-b (hash-get rsamp "host_total_bytes"))
             (lim-b (hash-get rsamp "rss_limit_bytes"))
             (add-b (* adapter-mib +mib-bytes+))
             (proj  (+ (max 0 rss-b) add-b))
             (tok?  (and (> tot-b 0) (>= rss-b 0)))
             (rok?  (and tok? (<= proj lim-b)))
             (both? (and hok? rok?))
             (rep   (hash-copy hrep)))
        (hash-put! rep "host_ram_admitted"    hok?)
        (hash-put! rep "rss_budget_admitted"  rok?)
        (hash-put! rep "admitted"             both?)
        (hash-put! rep "pid"                  (hash-get rsamp "pid"))
        (hash-put! rep "process_rss_bytes"    rss-b)
        (hash-put! rep "projected_rss_bytes"  proj)
        (hash-put! rep "host_total_bytes"     tot-b)
        (hash-put! rep "rss_limit_pct"        lim-pct)
        (hash-put! rep "rss_limit_bytes"      lim-b)
        (hash-put! rep "rss_headroom_bytes"   (hash-get rsamp "headroom_bytes"))
        (cond
         (both? (values #t 200 rep))
         ((not hok?) (values #f hcode rep))
         ((not tok?)
          (hash-put! rep "error" "host-total-ram-unavailable")
          (values #f 503 rep))
         (else
          (hash-put! rep "error" "process-rss-budget-exceeded")
          (values #f 503 rep)))))))

;; Power-proportional SoC TDP QoS tier selector (`formal contract` `TdpPowerEnvelopePolicy.`).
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

(def (%zc-mode-label (m : :fixnum)) => :symbol
  (cond ((fx= m +zc-mode-micro-stream+)     'zc-micro-stream)
        ((fx= m +zc-mode-full-file-1cb+)    'zc-full-file-1cb)
        ((fx= m +zc-mode-async-micro-ring+) 'zc-async-micro-ring)
        (else 'unknown)))

;; Unified Darwin pressure-adaptive zero-copy direct-file MoE mode selector (`formal contract`).
;;   - High pressure (`emmu_pressure >= 2`) OR `live_avail_mib < min_headroom_mib`
;;     -> Mode `2` (`'zc-async-micro-ring`, E-Core double-buffered ring, `<= 64 MiB mtlAlloc`).
;;   - Nominal / warm headroom (`emmu_pressure < 2` AND `live_avail_mib >= min_headroom_mib`)
;;     -> Mode `1` (`'zc-full-file-1cb`, 1-CB overlapping mmap strata).
;;   - Explicit `force-mode` in `{0, 1, 2}` overrides adaptive selection; any other value -> `400`.
;;   - Reports strict unload-before-load requirement (`active_big: 1 -> 0 -> 1`, peak `<= 1`)
;;     whenever `cur-mode in {0, 1, 2}` and `cur-mode != chosen-mode`.
(def (select-zerocopy-moe-pressure-mode min-headroom-mib: (min-mib 6144)
                                        cur-mode: (cur-m -1)
                                        force-mode: (force-m #f)
                                        extreme-pct: (ext-pct 8)
                                        sample: (sample-in #f))
  (cond
   ((or (not (integer? min-mib)) (<= min-mib 0))
    (values #f 400 (hash ("error" "invalid-min-headroom-mib"))))
   ((and force-m (not (and (fixnum? force-m) (fx>= force-m 0) (fx<= force-m 2))))
    (values #f 400 (hash ("error" "invalid-force-zerocopy-mode"))))
   ((not (and (fixnum? cur-m) (fx>= cur-m -1) (fx<= cur-m 2)))
    (values #f 400 (hash ("error" "invalid-current-zerocopy-mode"))))
   (else
    (let* ((s         (if (hash-table? sample-in)
                        sample-in
                        (sample-live-host-os-vm-pressure extreme-pct: ext-pct)))
           (avail-b   (or (hash-get s "avail_ram_bytes") 0))
           (avail-mib (if (< avail-b 0) 0 (quotient avail-b +mib-bytes+)))
           (emmu-p    (or (hash-get s "emmu_pressure") 3))
           (throttle? (or (>= emmu-p 2) (< avail-mib min-mib)))
           (adaptive  (if throttle? +zc-mode-async-micro-ring+ +zc-mode-full-file-1cb+))
           (chosen    (if force-m force-m adaptive))
           (switch?   (and (fx>= cur-m 0) (not (fx= cur-m chosen))))
           (peak-big  1))
      (values #t 200
              (hash ("chosen_mode"                 chosen)
                    ("chosen_mode_label"           (%zc-mode-label chosen))
                    ("adaptive_mode"               adaptive)
                    ("forced"                      (if force-m #t #f))
                    ("darwin_throttle"             throttle?)
                    ("release_pages"               (fx= chosen +zc-mode-async-micro-ring+))
                    ("cur_mode"                    cur-m)
                    ("mode_switch_required"        switch?)
                    ("unload_before_load_required" switch?)
                    ("max_active_big_executors"    peak-big)
                    ("live_avail_mib"              avail-mib)
                    ("min_headroom_mib"            min-mib)
                    ("emmu_pressure"               emmu-p)))))))

;; Algebraic effect handler for `'emmu/select-zerocopy-mode`.
;; Payload: `(list cur-mode)` or `(list cur-mode min-headroom-mib)` or `(list cur-mode min-mib force-mode)`.
(def (make-zerocopy-moe-pressure-effect-handler
       default-min-headroom-mib: (def-min 6144)
       sample-src: (s-src #f))
  (cons +emmu-effect-select-zerocopy-mode+
        (lambda (payload ek)
          (let* ((cur-m (list-ref payload 0))
                 (mmib  (if (>= (length payload) 2) (list-ref payload 1) def-min))
                 (fm    (if (>= (length payload) 3) (list-ref payload 2) #f))
                 (samp  (cond ((procedure? s-src) (s-src))
                              ((hash-table? s-src) s-src)
                              (else #f))))
            (let-values (((ok? code rep)
                          (select-zerocopy-moe-pressure-mode
                            min-headroom-mib: mmib cur-mode: cur-m
                            force-mode: fm sample: samp)))
              (hash-put! rep "ok" ok?)
              (hash-put! rep "status" code)
              (resume-effect-k! ek rep))))))

(def (make-fixed-kv-backend-handler (backend : :symbol) (extra-delta-ids : :list := '()))
  (cons +emmu-effect-select-kv-tier+
        (lambda (_payload ek)
          (resume-effect-k! ek (list backend extra-delta-ids)))))

(defstruct runtime-pressure-policy-adapter () final: #t)

(defmethod {avail-pct->pressure runtime-pressure-policy-adapter}
  (lambda (_self avail-pct) (os-avail-pct->emmu-pressure avail-pct)))
(defmethod {hw-memory->pressure runtime-pressure-policy-adapter}
  (lambda (_self total-mb avail-bytes vm-level)
    (hw-memory-sample->emmu-pressure total-mb avail-bytes vm-level)))
(defmethod {sample-host-vm-pressure runtime-pressure-policy-adapter}
  (lambda (_self) (sample-live-host-os-vm-pressure)))
(defmethod {sample-rss-oom-budget runtime-pressure-policy-adapter}
  (lambda (_self) (sample-process-rss-oom-budget)))
(defmethod {evaluate-ram-admission runtime-pressure-policy-adapter}
  (lambda (_self adapter-mib min-headroom-mib)
    (evaluate-live-ram-adapter-admission adapter-mib min-headroom-mib)))
(defmethod {evaluate-oom-rss-admission runtime-pressure-policy-adapter}
  (lambda (_self adapter-mib min-headroom-mib)
    (evaluate-adapter-oom-rss-admission adapter-mib min-headroom-mib)))
(defmethod {select-tdp-qos-tier runtime-pressure-policy-adapter}
  (lambda (_self cpu-e-core-us gpu-ffn-us)
    (select-policy-wave-tdp-qos-tier cpu-e-core-us gpu-ffn-us)))
(defmethod {select-zerocopy-mode runtime-pressure-policy-adapter}
  (lambda (_self) (select-zerocopy-moe-pressure-mode)))

(def (make-pressure-policy-iface)
  (PressurePolicyIface (make-runtime-pressure-policy-adapter)))
