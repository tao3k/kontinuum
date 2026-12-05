;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: ADR-0074 Overclock & Self-Evolution
;;; Observability Telemetry + Adaptive 3-Tier Transport Selector
;;; (`runtime/residency/overclock-telemetry.ss`, Phase 24).
;;;
;;; Pure domain module (ZERO `server/` imports):
;;;   - Exposes CBMC-verified 3-tier federated expert transport selection
;;;     (`same-host-shm` > `cross-host-raw-slab` > `local-nvme-mmap`, Lean Thm 23).
;;;   - Lock-free provider registration powering `/metrics` JSON & Prometheus text
;;;     exposition for the Open Multi-Cadence Self-Evolution Control Loop (Lean Thm 24).

(import :tao3k/kontinuum/csrc/ffi-engine)

(export select-expert-transport
        register-overclock-telemetry-provider!
        current-overclock-telemetry-payload
        render-overclock-prometheus-text)

(def %overclock-telemetry-provider (box #f))

;; CBMC-verified 3-tier adaptive transport selector (Lean 4 Theorem 23):
;; Returns `'same-host-shm`, `'cross-host-raw-slab`, or `'local-nvme-mmap`.
(def (select-expert-transport (same-host-shm-ok? : :boolean)
                              (shm-cost-ns : :integer)
                              (cross-host-roi-ok? : :boolean)
                              (net-cost-ns : :integer)
                              (nvme-cost-ns : :integer))
  => :symbol
  (let ((code (:- (c-kont-lazy-cluster-select-transport
                    (if same-host-shm-ok? 1 0) (max 0 shm-cost-ns)
                    (if cross-host-roi-ok? 1 0) (max 0 net-cost-ns)
                    (max 0 nvme-cost-ns))
                  :fixnum)))
    (cond
     ((fx= code 1) 'same-host-shm)
     ((fx= code 2) 'cross-host-raw-slab)
     (else 'local-nvme-mmap))))

(def (register-overclock-telemetry-provider! fn) => :void
  (set-box! %overclock-telemetry-provider fn)
  (void))

(def (current-overclock-telemetry-payload)
  (let ((fn (unbox %overclock-telemetry-provider)))
    (if (procedure? fn)
      (fn)
      (hash ("enabled" #f)))))

(def (%hnum h k (defv 0))
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (number? v) v defv)))

;; Render Prometheus exposition text from any overclock/evolution telemetry hash.
(def (render-overclock-prometheus-text (snap :~ hash-table?)) => :string
  (let* ((evo   (hash-get snap "self_evolution"))
         (lines (list
                  (string-append "kontinuum_overclock_usable_bytes "
                                 (number->string (%hnum snap "usable_bytes")))
                  (string-append "kontinuum_overclock_floor_bytes "
                                 (number->string (%hnum snap "floor_bytes")))
                  (string-append "kontinuum_overclock_host_safe_headroom_bytes "
                                 (number->string (%hnum snap "host_safe_headroom")))
                  (string-append "kontinuum_overclock_cluster_safe_headroom_bytes "
                                 (number->string (%hnum snap "cluster_safe_headroom")))
                  (string-append "kontinuum_overclock_tier1_hot_pool_bytes "
                                 (number->string (%hnum snap "hot_pool_bytes")))
                  (string-append "kontinuum_overclock_tier1_dispatch_hits_total "
                                 (number->string (%hnum snap "hot_pool_dispatch_hits")))
                  (string-append "kontinuum_overclock_c11_cooldown_epochs "
                                 (number->string (%hnum snap "c11_cooldown_epochs")))
                  (string-append "kontinuum_self_evolution_generation "
                                 (number->string (%hnum evo "generation")))
                  (string-append "kontinuum_self_evolution_promotions_total "
                                 (number->string (%hnum evo "promotions")))
                  (string-append "kontinuum_self_evolution_rollbacks_total "
                                 (number->string (%hnum evo "rollbacks")))
                  (string-append "kontinuum_self_evolution_rejected_unsafe_total "
                                 (number->string (%hnum evo "rejected_unsafe")))
                  (string-append "kontinuum_cadence_stage_count "
                                 (number->string (%hnum snap "stage_count"))))))
    (let lp ((xs lines) (acc ""))
      (if (null? xs)
        acc
        (lp (cdr xs) (string-append acc (car xs) "\n"))))))
