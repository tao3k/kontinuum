;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/single-machine-residency-bootstrap
;;; Feature:   Single-Machine Low-Memory Floor & Dual-Track Co-Residency Bootstrap
;;;            (`REQ-DELC-26`, `RT-64`, `RT-69`):
;;;   - Probes real host physical RAM & available headroom via `host-os-probe`.
;;;   - Creates the single-authority `MemoryFloorGovernor`, admits the primary
;;;     generative track (`'primary-gen`), binds `memory-governor`, `delc-session`,
;;;     and process default telemetry to the SAME governor instance.
;;;   - Gates auxiliary decision-head track mounting AND external draft mounting
;;;     strictly through `MemoryFloorGovernor` admission BEFORE allocating a second
;;;     Metal session; fails closed cleanly without OOM/swap thrash when host RAM
;;;     or the 5 GiB floor cannot safely co-host two models.
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO `:t`/`Any`.

(import :tao3k/kontinuum/runtime/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/http-plane/decision-head-runtime
        :tao3k/kontinuum/reasoning/temporal-causality/decision-head)

(export (struct-out single-machine-residency-binding)
        bootstrap-single-machine-residency!
        admit-and-install-aux-decision-track!
        admit-external-draft-track!
        shutdown-single-machine-residency!)

(defstruct single-machine-residency-binding
  (floor-gov
   (host-total-mib  : :fixnum)
   (host-avail-mib  : :fixnum)
   (host-pressure   : :symbol)
   (primary-admitted? : :boolean)
   (primary-reason  : :symbol)
   (aux-admitted?   : :boolean)
   (aux-reason      : :symbol))
  final: #t)

(def (%file-size-bytes-safe (p : :string)) => :integer
  (with-catch
    (lambda (_e) 0)
    (lambda ()
      (if (and (string? p) (file-exists? p))
        (file-info-size (file-info p))
        0))))

;; Bootstrap single-authority `MemoryFloorGovernor`, admit `'primary-gen`, and wire
;; serving-plane `memory-governor` + `delc-session` + process default telemetry.
(def (bootstrap-single-machine-residency! (mmap-bytes : :integer)
                                          (arena-and-ssm-mib : :fixnum)
                                          (n-layers : :fixnum)
                                          (rolling-cold-layers : :fixnum)
                                          (requested-budget-mib : :fixnum)
                                          (evict-slices-fn #f))
  => single-machine-residency-binding
  (let-values (((fg reason host-tot host-avail host-pres)
                (make-host-probed-memory-floor-governor requested-budget-mib)))
    (if (not (memory-floor-gov? fg))
      (make-single-machine-residency-binding #f host-tot host-avail host-pres #f reason #f 'unmounted)
      (let* ((eff-fl   (memory-floor-gov-effective-floor-mib fg))
             (mmap-mib (fxmax 64 (quotient (+ (max 0 mmap-bytes) (* 1024 1024) -1) (* 1024 1024))))
             (pri-spec (derive-streaming-model-floor-spec
                         'primary-gen mmap-mib arena-and-ssm-mib n-layers rolling-cold-layers eff-fl))
             (verdict  (floor-governor-admit-model! fg pri-spec))
             (ok?      (floor-admission-verdict-admitted? verdict)))
        (when (and ok? (procedure? evict-slices-fn))
          (floor-governor-register-model-actuator! fg 'primary-gen evict-slices-fn: evict-slices-fn))
        (floor-governor-install-process-default! fg)
        (memory-governor-attach-floor-governor! fg)
        (delc-session-attach-floor-governor! fg 'delc-session)
        (make-single-machine-residency-binding
          fg host-tot host-avail host-pres ok?
          (floor-admission-verdict-reason verdict) #f 'unmounted)))))

;; Gate `install-live-decision-head-runtime!` strictly through `MemoryFloorGovernor`.
;; Returns `(values rt-or-#f admitted? reason)`.
(def (admit-and-install-aux-decision-track! (binding : single-machine-residency-binding)
                                            (model-dir : :string)
                                            decision-head
                                            (dtype-req : :string := "q4_0")
                                            (max-seq : :fixnum := 4096)
                                            (gdn-slots : :fixnum := 12))
  (let ((fg (single-machine-residency-binding-floor-gov binding)))
    (cond
      ((not (decision-head? decision-head))
       (values #f #f 'no-decision-head))
      ((or (not (memory-floor-gov? fg))
           (not (single-machine-residency-binding-primary-admitted? binding)))
       (set! (single-machine-residency-binding-aux-admitted? binding) #f)
       (set! (single-machine-residency-binding-aux-reason binding) 'residency-guard-unavailable)
       (values #f #f 'residency-guard-unavailable))
      (else
       (let-values (((gguf _tok) (discover-decision-head-gguf-and-tok model-dir dtype-req)))
         (if (not (and (string? gguf) (file-exists? gguf)))
           (begin
             (set! (single-machine-residency-binding-aux-admitted? binding) #f)
             (set! (single-machine-residency-binding-aux-reason binding) 'aux-gguf-missing)
             (values #f #f 'aux-gguf-missing))
           (let* ((gbytes (if (fx> (%file-size-bytes-safe gguf) 0) (%file-size-bytes-safe gguf) (* 512 1024 1024)))
                  (aspec  (derive-aux-decision-floor-spec 'aux-decision gbytes gdn-slots max-seq))
                  (rt     (install-live-decision-head-runtime!
                            model-dir decision-head dtype-req max-seq
                            floor-gov: fg model-spec: aspec)))
             (if (live-decision-head-runtime? rt)
               (begin
                 (set! (single-machine-residency-binding-aux-admitted? binding) #t)
                 (set! (single-machine-residency-binding-aux-reason binding) 'admitted)
                 (values rt #t 'admitted))
               (begin
                 (set! (single-machine-residency-binding-aux-admitted? binding) #f)
                 (set! (single-machine-residency-binding-aux-reason binding) 'blocked-by-single-machine-floor)
                 (values #f #f 'blocked-by-single-machine-floor))))))))))

;; Gate external draft model admission through `MemoryFloorGovernor` before Metal allocation.
(def (admit-external-draft-track! (binding : single-machine-residency-binding)
                                  (draft-dir : :string)
                                  (draft-dtype : :string := "q4_0")
                                  (max-seq : :fixnum := 4096))
  (let ((fg (single-machine-residency-binding-floor-gov binding)))
    (cond
      ((not (memory-floor-gov? fg))
       (values #f 'residency-guard-unavailable))
      ((or (not (string? draft-dir)) (not (file-exists? draft-dir)))
       (values #f 'draft-dir-missing))
      (else
       (let-values (((gguf _tok) (discover-decision-head-gguf-and-tok draft-dir draft-dtype)))
         (let* ((gbytes (if (and (string? gguf) (file-exists? gguf)) (%file-size-bytes-safe gguf) (* 512 1024 1024)))
                (dspec  (derive-aux-decision-floor-spec 'aux-draft gbytes 4 max-seq))
                (v      (floor-governor-admit-model! fg dspec)))
           (values (floor-admission-verdict-admitted? v)
                   (floor-admission-verdict-reason v))))))))

(def (shutdown-single-machine-residency! binding) => :void
  (when (single-machine-residency-binding? binding)
    (let ((fg (single-machine-residency-binding-floor-gov binding)))
      (decision-head-runtime-attach-floor-governor! #f)
      (delc-session-attach-floor-governor! #f)
      (memory-governor-attach-floor-governor! #f)
      (floor-governor-install-process-default! #f)
      (when (memory-floor-gov? fg)
        (floor-governor-release-model! fg 'aux-decision)
        (floor-governor-release-model! fg 'aux-draft)
        (floor-governor-release-model! fg 'primary-gen)
        (floor-governor-close! fg))))
  (void))
