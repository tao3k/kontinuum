;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigCliBridge
;;;
;;; Unified `kontinuum` CLI & Server Bridge for `Runtime.config`:
;;; connects `serve --config-dir <DIR>` and `config sync|show|status|reload|rollback|check`
;;; to `Runtime.config`'s declarative `<DIR>/interface.ss` loader with lock-free
;;; `:std/sync/atomic` hot-path caches for `serving`, `models`, `grammars`, and
;;; `tile-catalog` domains.
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .@ .has? object?)
        :tao3k/kontinuum/std/contracts/active-dynamic-config-capability
        :tao3k/kontinuum/profiles/config/objects
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-abliterated?)
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock HeadroomOverclockEngine.)
        "dynamic-config.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists? host-storage-read-file-string)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln))

(export
  install-active-serve-dynamic-config!
  with-active-serve-dynamic-config
  bootstrap-serve-dynamic-config!
  refresh-serve-dynamic-config-cache!
  poll-serve-dynamic-config!
  poll-serve-dynamic-config-throttled!
  set-serve-dynamic-config-poll-stride!
  active-serve-config-snapshot
  active-serve-dynamic-config-runtime
  active-serve-preset-id
  set-active-serve-preset-id!
  active-serve-config-proto
  active-serve-config-desc
  active-serve-models-desc
  active-serve-grammars-desc
  active-serve-tile-catalog-desc
  active-serve-epistemic-annihilation-desc
  active-serve-dynamical-stability-desc
  active-serve-dynamical-stability-enabled?
  active-serve-dynamical-stability-enabled-for-profile?
  active-serve-headroom-proto
  active-headroom-moe-burst-normal
  active-headroom-moe-burst-warn
  active-headroom-prefill-cold-union-cap
  active-headroom-think-min-bkl-residency-pct
  active-headroom-bkl-single-cb-min-cap-pct
  active-headroom-mtp-min-avail-mib
  active-headroom-mtp-rollout-cap
  active-headroom-unique-anchor-suffix-enabled?
  active-tile-catalog-platform-id
  active-tile-catalog-sram-ceiling-bytes
  active-tile-catalog-bundle-dir
  active-tile-catalog-drift-threshold-bps
  active-tile-catalog-auto-persist?
  active-tile-catalog-calibration-factors
  active-grammar-max-lr-states
  active-grammar-max-productions
  active-grammar-max-compile-ms
  active-grammar-min-seen-for-auto-synthesis
  active-grammar-cached-lr-step-max-us
  active-grammar-meta-synthesis-enabled?
  active-serve-default-model-id
  active-serve-model-profile-ids
  active-serve-default-max-tokens
  active-serve-enable-thinking?
  active-serve-thinking-mode
  active-serve-think-min-budget
  active-serve-think-stable-convergence-k
  active-serve-thinking-max-tokens
  active-serve-answer-max-tokens
  active-serve-fact-projection-mode
  active-serve-rewind-role-boundary?
  active-serve-gdn-snapshot-slots
  active-serve-context-max-tokens
  active-serve-max-completion-tokens
  active-serve-default-completion-tokens
  active-serve-kv-ring-max-tokens
  active-serve-kv-ring-low-ram-tokens
  run-kontinuum-config-subcommand!)

;; Immutable tear-free single-snapshot bundle published via one acquire/release atomic box.
(defstruct serve-config-snapshot (rt gen proto desc) final: #t)

;; Wait-free tear-free `:std/sync/atomic` single-snapshot boxes refreshed on generation flip.
(def *active-serving-snapshot-ab*      (make-atomic-box #f))
(def *active-models-snapshot-ab*       (make-atomic-box #f))
(def *active-grammars-snapshot-ab*               (make-atomic-box #f))
(def *active-tile-catalog-snapshot-ab*           (make-atomic-box #f))
(def *active-epistemic-annihilation-snapshot-ab* (make-atomic-box #f))
(def *active-dynamical-stability-snapshot-ab*    (make-atomic-box #f))
(def *active-headroom-snapshot-ab*               (make-atomic-box #f))
(def *active-serve-preset-ab*          (make-atomic-box #f))
(def *serve-config-ticks-af*          (make-atomic-fxbox 0))
(def *serve-config-stride-af*         (make-atomic-fxbox 64))

(def (active-serve-dynamic-config-runtime)
  (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
    (or (and snap (serve-config-snapshot-rt snap))
        (active-dynamic-config-handle))))

(def (install-active-serve-dynamic-config! rt)
  (if rt
    (register-active-dynamic-config-capability!
      (make-active-dynamic-config-capability 'serve-dynamic-config rt))
    (unregister-active-dynamic-config-capability!))
  (%refresh-serve-hot-caches! rt)
  rt)

(def (with-active-serve-dynamic-config rt thunk)
  (let ((prev (active-serve-dynamic-config-runtime)))
    (unwind-protect
      (begin
        (install-active-serve-dynamic-config! rt)
        (thunk))
      (install-active-serve-dynamic-config! prev))))

(def (active-serve-preset-id)
  (atomic-box-ref *active-serve-preset-ab* (memory-order acquire)))

(def (set-active-serve-preset-id! preset-id)
  (atomic-box-set! *active-serve-preset-ab*
                   (and (string? preset-id) (fx> (string-length preset-id) 0) preset-id)
                   (memory-order release))
  #t)

(def (%refresh-serve-hot-caches! rt)
  (if rt
    (let ((dids (dynamic-config-domain-ids rt)))
      (when (memq 'serving dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'serving))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-serving-snapshot-ab* bundle (memory-order release))))
      (when (memq 'models dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'models))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-models-snapshot-ab* bundle (memory-order release))))
      (when (memq 'grammars dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'grammars))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-grammars-snapshot-ab* bundle (memory-order release))))
      (when (memq 'tile-catalog dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'tile-catalog))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-tile-catalog-snapshot-ab* bundle (memory-order release))))
      (when (memq 'epistemic-annihilation dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'epistemic-annihilation))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-epistemic-annihilation-snapshot-ab* bundle (memory-order release))))
      (when (memq 'dynamical-stability dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'dynamical-stability))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-dynamical-stability-snapshot-ab* bundle (memory-order release))))
      (when (memq 'headroom dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'headroom))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-headroom-snapshot-ab* bundle (memory-order release))))
      #t)
    (begin
      (atomic-box-set! *active-serving-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-models-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-grammars-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-tile-catalog-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-epistemic-annihilation-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-dynamical-stability-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-headroom-snapshot-ab* #f (memory-order release))
      #f)))

(def (refresh-serve-dynamic-config-cache! (rt-override #f))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (rt   (or rt-override
                   (and snap (serve-config-snapshot-rt snap))
                   (active-dynamic-config-handle))))
    (when rt
      (register-active-dynamic-config-capability!
        (make-active-dynamic-config-capability 'serve-dynamic-config rt))
      (%refresh-serve-hot-caches! rt))
    #t))

(def (set-serve-dynamic-config-poll-stride! stride)
  (atomic-fxbox-set! *serve-config-stride-af*
                     (if (and (fixnum? stride) (fx> stride 0)) stride 1)
                     (memory-order release))
  (atomic-fxbox-set! *serve-config-ticks-af* 0 (memory-order release))
  #t)

(def (bootstrap-serve-dynamic-config! config-dir
                                      (iface DefaultConfigInterface.)
                                      preset: (preset-id #f))
  (let ((has-dir?    (and (string? config-dir) (fx> (string-length config-dir) 0)))
        (has-preset? (and (string? preset-id)  (fx> (string-length preset-id) 0))))
    (if (or has-dir? has-preset?)
      (let ((rt (make-dynamic-config-runtime iface config-dir: (and has-dir? config-dir)))
            (n  0))
        (when has-preset?
          (let-values (((ok? res) (dynamic-config-apply-preset! rt preset-id)))
            (unless ok?
              (error "Runtime.config: failed to apply startup workload preset"
                     preset-id (hash-get res "error")))
            (set-active-serve-preset-id! preset-id)
            (set! n (fx+ n 1))))
        (when has-dir?
          (dynamic-config-sync-dir! rt config-dir)
          (set! n (fx+ n (dynamic-config-load-dir! rt config-dir)))
          (dynamic-config-watch-dir! rt config-dir))
        (install-active-serve-dynamic-config! rt)
        (values rt n))
      (values #f 0))))

(def (%serve-snapshot-stale? rt)
  (let ((dids (dynamic-config-domain-ids rt)))
    (or (and (memq 'serving dids)
             (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'serving)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'models dids)
             (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'models)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'grammars dids)
             (let ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'grammars)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'tile-catalog dids)
             (let ((snap (atomic-box-ref *active-tile-catalog-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'tile-catalog)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'epistemic-annihilation dids)
             (let ((snap (atomic-box-ref *active-epistemic-annihilation-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'epistemic-annihilation)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'dynamical-stability dids)
             (let ((snap (atomic-box-ref *active-dynamical-stability-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'dynamical-stability)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'headroom dids)
             (let ((snap (atomic-box-ref *active-headroom-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'headroom)
                              (serve-config-snapshot-gen snap)))))))))

(def (poll-serve-dynamic-config!)
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (rt   (or (active-dynamic-config-handle)
                   (and snap (serve-config-snapshot-rt snap)))))
    (if rt
      (let ((n (dynamic-config-poll-watched! rt)))
        (when (or (fx> n 0) (%serve-snapshot-stale? rt))
          (%refresh-serve-hot-caches! rt))
        n)
      0)))

(def (poll-serve-dynamic-config-throttled!)
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (rt   (or (active-dynamic-config-handle)
                   (and snap (serve-config-snapshot-rt snap)))))
    (if (not rt)
      0
      (let* ((ticks  (fx+ (atomic-fxbox-fetch-add! *serve-config-ticks-af* 1 (memory-order acquire-release)) 1))
             (stride (atomic-fxbox-ref *serve-config-stride-af* (memory-order acquire))))
        (if (fx< ticks stride)
          0
          (begin
            (atomic-fxbox-set! *serve-config-ticks-af* 0 (memory-order release))
            (let ((n (dynamic-config-poll-watched! rt)))
              (when (or (fx> n 0) (%serve-snapshot-stale? rt))
                (%refresh-serve-hot-caches! rt))
              n)))))))

;; Tear-free O(1) snapshot reader returning `(values gen proto desc)`.
(def (active-serve-config-snapshot (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((eq? domain-id 'models)
    (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((eq? domain-id 'grammars)
    (let ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((or (eq? domain-id 'tile-catalog) (eq? domain-id 'operator-catalog))
    (let ((snap (atomic-box-ref *active-tile-catalog-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((or (eq? domain-id 'epistemic-annihilation) (eq? domain-id 'annihilation-plane))
    (let ((snap (atomic-box-ref *active-epistemic-annihilation-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((or (eq? domain-id 'dynamical-stability) (eq? domain-id 'stability-governor))
    (let ((snap (atomic-box-ref *active-dynamical-stability-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((eq? domain-id 'headroom)
    (let ((snap (atomic-box-ref *active-headroom-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   (else
    (let ((rt (active-dynamic-config-handle)))
      (if rt
        (let ((s (dynamic-config-active-snapshot rt domain-id)))
          (values (vector-ref s 0) (vector-ref s 1) (vector-ref s 2)))
        (values -1 #f #f))))))

;; Lock-free O(1) read of the active immutable POO prototype / lowered struct.
(def (active-serve-config-proto (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((eq? domain-id 'models)
    (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((eq? domain-id 'grammars)
    (let ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((or (eq? domain-id 'tile-catalog) (eq? domain-id 'operator-catalog))
    (let ((snap (atomic-box-ref *active-tile-catalog-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((or (eq? domain-id 'epistemic-annihilation) (eq? domain-id 'annihilation-plane))
    (let ((snap (atomic-box-ref *active-epistemic-annihilation-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((or (eq? domain-id 'dynamical-stability) (eq? domain-id 'stability-governor))
    (let ((snap (atomic-box-ref *active-dynamical-stability-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((eq? domain-id 'headroom)
    (let ((snap (atomic-box-ref *active-headroom-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   (else
    (let ((rt (active-dynamic-config-handle)))
      (and rt (dynamic-config-active-proto rt domain-id))))))

(def (active-serve-config-desc (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((eq? domain-id 'models)
    (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((eq? domain-id 'grammars)
    (let ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((or (eq? domain-id 'tile-catalog) (eq? domain-id 'operator-catalog))
    (let ((snap (atomic-box-ref *active-tile-catalog-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((or (eq? domain-id 'epistemic-annihilation) (eq? domain-id 'annihilation-plane))
    (let ((snap (atomic-box-ref *active-epistemic-annihilation-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((or (eq? domain-id 'dynamical-stability) (eq? domain-id 'stability-governor))
    (let ((snap (atomic-box-ref *active-dynamical-stability-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((eq? domain-id 'headroom)
    (let ((snap (atomic-box-ref *active-headroom-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   (else
    (let ((rt (active-dynamic-config-handle)))
      (and rt (dynamic-config-active-desc rt domain-id))))))

(def (active-serve-models-desc)
  (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
    (and snap (serve-config-snapshot-desc snap))))

(def (active-serve-grammars-desc)
  (let ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire))))
    (and snap (serve-config-snapshot-desc snap))))

(def (active-serve-tile-catalog-desc)
  (let ((snap (atomic-box-ref *active-tile-catalog-snapshot-ab* (memory-order acquire))))
    (and snap (serve-config-snapshot-desc snap))))

(def (active-serve-epistemic-annihilation-desc)
  (let ((snap (atomic-box-ref *active-epistemic-annihilation-snapshot-ab* (memory-order acquire))))
    (and snap (serve-config-snapshot-desc snap))))

(def (active-serve-dynamical-stability-desc)
  (let ((snap (atomic-box-ref *active-dynamical-stability-snapshot-ab* (memory-order acquire))))
    (and snap (serve-config-snapshot-desc snap))))

(def (%env-uncensored-enhance-override)
  (let ((raw (or (getenv "KONTINUUM_UNCENSORED_ENHANCE" #f)
                 (getenv "KONTINUUM_STABILITY_MODE" #f))))
    (if (not (and (string? raw) (fx> (string-length raw) 0)))
      'auto
      (let ((s (string-downcase raw)))
        (cond
          ((or (string=? s "off") (string=? s "0") (string=? s "false") (string=? s "none")) 'off)
          ((or (string=? s "on")  (string=? s "1") (string=? s "true"))                      'on)
          (else 'auto))))))

(def (active-serve-dynamical-stability-enabled?) => :boolean
  (let ((ov (%env-uncensored-enhance-override)))
    (cond
      ((eq? ov 'off) #f)
      ((eq? ov 'on)  #t)
      (else
       (let ((d (active-serve-dynamical-stability-desc)))
         (and (dynamical-stability-desc? d)
              (dynamical-stability-desc-enabled d)
              #t))))))

;; Profile-driven automatic activation (with explicit `KONTINUUM_UNCENSORED_ENHANCE=off|on|auto` A/B override):
;;   - `#f` unconditionally when `KONTINUUM_UNCENSORED_ENHANCE=off` (pure raw model ablation);
;;   - `#t` unconditionally when `KONTINUUM_UNCENSORED_ENHANCE=on`;
;;   - `#t` if Dynamic Config forces `enabled: #t` globally;
;;   - `#t` if `auto-enable-abliterated` is `#t` (default) AND `profile-ref` resolves
;;     to an abliterated/uncensored `ModelProfile.` (`abliterated: #t`);
;;   - `#f` otherwise (strictly zero overhead on standard models or when disabled via Dynamic Config).
(def (%resolve-profile-abliterated? profile-ref) => :boolean
  (cond
    ((object? profile-ref) (model-profile-abliterated? profile-ref))
    ((symbol? profile-ref) (model-profile-abliterated? (resolve-model-profile profile-ref)))
    ((and (string? profile-ref) (fx> (string-length profile-ref) 0))
     (model-profile-abliterated? (resolve-model-profile (string->symbol profile-ref))))
    (else #f)))

(def (active-serve-dynamical-stability-enabled-for-profile? (profile-ref #f)) => :boolean
  (let ((ov (%env-uncensored-enhance-override)))
    (cond
      ((eq? ov 'off) #f)
      ((eq? ov 'on)  #t)
      (else
       (let* ((d       (active-serve-dynamical-stability-desc))
              (forced? (and (dynamical-stability-desc? d) (dynamical-stability-desc-enabled d)))
              (auto?   (if (dynamical-stability-desc? d)
                         (dynamical-stability-desc-auto-enable-abliterated d)
                         #t)))
         (if (or forced? (and auto? (%resolve-profile-abliterated? profile-ref)))
           #t
           #f))))))

(def (active-serve-headroom-proto)
  (let ((snap (atomic-box-ref *active-headroom-snapshot-ab* (memory-order acquire))))
    (or (and snap (serve-config-snapshot-proto snap))
        HeadroomOverclockEngine.)))

(def (active-headroom-moe-burst-normal (fallback 16))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p moe-burst-normal)) (.@ p moe-burst-normal) fallback)))

(def (active-headroom-moe-burst-warn (fallback 10))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p moe-burst-warn)) (.@ p moe-burst-warn) fallback)))

(def (active-headroom-prefill-cold-union-cap (fallback 8))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p prefill-cold-union-cap)) (.@ p prefill-cold-union-cap) fallback)))

(def (active-headroom-think-min-bkl-residency-pct (fallback 26))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p think-min-bkl-residency-pct)) (.@ p think-min-bkl-residency-pct) fallback)))

(def (active-headroom-bkl-single-cb-min-cap-pct (fallback 28))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p bkl-single-cb-min-cap-pct)) (.@ p bkl-single-cb-min-cap-pct) fallback)))

(def (active-headroom-mtp-min-avail-mib (fallback 24576))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p mtp-min-avail-mib)) (.@ p mtp-min-avail-mib) fallback)))

(def (active-headroom-mtp-rollout-cap (fallback 3))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p mtp-rollout-cap)) (.@ p mtp-rollout-cap) fallback)))

(def (active-headroom-unique-anchor-suffix-enabled? (fallback #t))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p unique-anchor-suffix-enabled))
      (and (.@ p unique-anchor-suffix-enabled) #t)
      fallback)))

(def (active-tile-catalog-platform-id (fallback 'macos-apple-pro))
  (let ((d (active-serve-tile-catalog-desc)))
    (if (tile-catalog-desc? d)
      (tile-catalog-desc-target-platform-id d)
      fallback)))

(def (active-tile-catalog-sram-ceiling-bytes (fallback 32768))
  (let ((d (active-serve-tile-catalog-desc)))
    (if (tile-catalog-desc? d)
      (tile-catalog-desc-max-sram-ceiling-bytes d)
      fallback)))

(def (active-tile-catalog-bundle-dir (fallback ""))
  (let ((d (active-serve-tile-catalog-desc)))
    (if (tile-catalog-desc? d)
      (tile-catalog-desc-catalog-bundle-dir d)
      fallback)))

(def (active-tile-catalog-drift-threshold-bps (fallback 11500))
  (let ((d (active-serve-tile-catalog-desc)))
    (if (tile-catalog-desc? d)
      (tile-catalog-desc-drift-threshold-bps d)
      fallback)))

(def (active-tile-catalog-auto-persist? (fallback #t))
  (let ((d (active-serve-tile-catalog-desc)))
    (if (tile-catalog-desc? d)
      (tile-catalog-desc-auto-persist-cadence-promotions d)
      fallback)))

(def (active-tile-catalog-calibration-factors (fallback '(1.0 1.0 1.0)))
  (let ((d (active-serve-tile-catalog-desc)))
    (if (tile-catalog-desc? d)
      (list (tile-catalog-desc-coalesced-narrow-factor d)
            (tile-catalog-desc-zero-shift-factor d)
            (tile-catalog-desc-fp32-epilogue-factor d))
      fallback)))

(def (active-grammar-max-lr-states (fallback 4096))
  (let* ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (grammar-catalog-desc? d)
      (grammar-catalog-desc-max-lr-states d)
      fallback)))

(def (active-grammar-max-productions (fallback 1024))
  (let* ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (grammar-catalog-desc? d)
      (grammar-catalog-desc-max-productions d)
      fallback)))

(def (active-grammar-max-compile-ms (fallback 50))
  (let* ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (grammar-catalog-desc? d)
      (grammar-catalog-desc-max-compile-ms d)
      fallback)))

(def (active-grammar-min-seen-for-auto-synthesis (fallback 2))
  (let* ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (grammar-catalog-desc? d)
      (grammar-catalog-desc-min-seen-for-auto-synthesis d)
      fallback)))

(def (active-grammar-cached-lr-step-max-us (fallback 50))
  (let* ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (grammar-catalog-desc? d)
      (grammar-catalog-desc-cached-lr-step-max-us d)
      fallback)))

(def (active-grammar-meta-synthesis-enabled? (fallback #t))
  (let* ((snap (atomic-box-ref *active-grammars-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (grammar-catalog-desc? d)
      (grammar-catalog-desc-allow-meta-grammar-synthesis d)
      fallback)))

(def (active-serve-default-model-id (fallback "qwen4-35b-a3b-moe"))
  (let* ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (model-catalog-desc? d)
      (model-catalog-desc-default-model-id d)
      fallback)))

(def (active-serve-model-profile-ids (fallback '(qwen4-35b-a3b-moe)))
  (let* ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (model-catalog-desc? d)
      (model-catalog-desc-active-profile-ids d)
      fallback)))

(def (active-serve-default-max-tokens (fallback 32))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-max-gen-tokens d)
      fallback)))

(def (active-serve-enable-thinking? (fallback #t))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-enable-thinking d)
      fallback)))

(def (active-serve-thinking-mode (fallback 'exact-lossless))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-thinking-mode d)
      fallback)))

(def (active-serve-think-min-budget (fallback 32))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-think-min-budget d)
      fallback)))

(def (active-serve-think-stable-convergence-k (fallback 3))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-think-stable-convergence-k d)
      fallback)))

(def (active-serve-thinking-max-tokens (fallback 256))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-thinking-max-tokens d)
      fallback)))

(def (active-serve-answer-max-tokens (fallback 128))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-answer-max-tokens d)
      fallback)))

(def (active-serve-fact-projection-mode (fallback 'dfa-constrained))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-fact-projection-mode d)
      fallback)))

(def (active-serve-rewind-role-boundary? (fallback #t))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-rewind-role-boundary d)
      fallback)))

(def (active-serve-gdn-snapshot-slots (fallback 4))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-gdn-snapshot-slots d)
      fallback)))

(def (active-serve-context-max-tokens (fallback 10000000))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-context-max-tokens d)
      fallback)))

(def (active-serve-max-completion-tokens (fallback 65536))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-max-completion-tokens d)
      fallback)))

(def (active-serve-default-completion-tokens (fallback 16384))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-default-completion-tokens d)
      fallback)))

(def (active-serve-kv-ring-max-tokens (fallback 32768))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-kv-ring-max-tokens d)
      fallback)))

(def (active-serve-kv-ring-low-ram-tokens (fallback 8192))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-kv-ring-low-ram-tokens d)
      fallback)))

(def (%parse-config-dir-arg args)
  (let lp ((xs args) (dir #f) (dom #f) (patch-json #f) (patch-file #f) (preset #f))
    (cond
     ((null? xs) (values dir dom patch-json patch-file preset))
     ((and (or (string=? (car xs) "--config-dir") (string=? (car xs) "-c"))
           (pair? (cdr xs)))
      (lp (cddr xs) (cadr xs) dom patch-json patch-file preset))
     ((and (string=? (car xs) "--domain") (pair? (cdr xs)))
      (lp (cddr xs) dir (string->symbol (cadr xs)) patch-json patch-file preset))
     ((and (string=? (car xs) "--patch-json") (pair? (cdr xs)))
      (lp (cddr xs) dir dom (cadr xs) patch-file preset))
     ((and (string=? (car xs) "--patch-file") (pair? (cdr xs)))
      (lp (cddr xs) dir dom patch-json (cadr xs) preset))
     ((and (string=? (car xs) "--preset") (pair? (cdr xs)))
      (lp (cddr xs) dir dom patch-json patch-file (cadr xs)))
     ((not dir)
      (lp (cdr xs) (car xs) dom patch-json patch-file preset))
     (else
      (lp (cdr xs) dir dom patch-json patch-file preset)))))

(def (run-kontinuum-config-subcommand! args (iface DefaultConfigInterface.))
  (if (or (null? args)
          (string=? (car args) "help")
          (string=? (car args) "--help")
          (string=? (car args) "-h"))
    (begin
      (host-console-displayln "Usage:")
      (host-console-displayln "  kontinuum config sync        --config-dir <DIR>")
      (host-console-displayln "  kontinuum config show        --config-dir <DIR> [--domain <id>]")
      (host-console-displayln "  kontinuum config status      --config-dir <DIR>")
      (host-console-displayln "  kontinuum config check       --config-dir <DIR>")
      (host-console-displayln "  kontinuum config domains     --config-dir <DIR>")
      (host-console-displayln "  kontinuum config doctor      --config-dir <DIR>")
      (host-console-displayln "  kontinuum config export      --config-dir <DIR>")
      (host-console-displayln "  kontinuum config presets     --config-dir <DIR>")
      (host-console-displayln "  kontinuum config plan-preset --config-dir <DIR> --preset <id>")
      (host-console-displayln "  kontinuum config schema      --config-dir <DIR> [--domain <id>]")
      (host-console-displayln "  kontinuum config explain     --config-dir <DIR> [--domain <id>]")
      (host-console-displayln "  kontinuum config history     --config-dir <DIR> [--domain <id>]")
      (host-console-displayln "  kontinuum config plan        --config-dir <DIR> [--domain <id>] (--patch-json <JSON> | --patch-file <FILE>)")
      (host-console-displayln "  kontinuum config reload      --config-dir <DIR> --domain <id> (--patch-json <JSON> | --patch-file <FILE>)")
      (host-console-displayln "  kontinuum config rollback    --config-dir <DIR> --domain <id>")
      0)
    (let ((action (car args)))
      (let-values (((dir dom patch-json patch-file preset) (%parse-config-dir-arg (cdr args))))
        (if (not (and (string? dir) (fx> (string-length dir) 0)))
          (begin
            (host-console-displayln "ERROR: missing --config-dir <DIR>")
            2)
          (let ((rt (make-dynamic-config-runtime iface config-dir: dir)))
            (cond
             ((string=? action "sync")
              (dynamic-config-sync-dir! rt dir)
              (host-console-displayln "CONFIG_SYNC_OK dir=" dir " domains=" (dynamic-config-domain-ids rt))
              0)
             ((string=? action "show")
              (dynamic-config-load-dir! rt dir)
              (let ((dids (if dom (list dom) (dynamic-config-domain-ids rt))))
                (for-each
                  (lambda (d)
                    (host-console-displayln "[" d "] " (dynamic-config-export-json-string rt d)))
                  dids))
              0)
             ((string=? action "status")
              (dynamic-config-load-dir! rt dir)
              (let* ((res (dynamic-config-active-tile-catalog-status-hash rt))
                     (ok? (hash-get res "ok")))
                (host-console-displayln (json->string res))
                (if ok? 0 2)))
             ((string=? action "domains")
              (dynamic-config-load-dir! rt dir)
              (host-console-displayln (json->string (dynamic-config-domains-manifest-hash rt)))
              0)
             ((string=? action "doctor")
              (dynamic-config-load-dir! rt dir)
              (let* ((res (dynamic-config-doctor-hash rt))
                     (ok? (hash-get res "ok")))
                (host-console-displayln (json->string res))
                (if ok? 0 2)))
             ((string=? action "export")
              (dynamic-config-load-dir! rt dir)
              (host-console-displayln (json->string (dynamic-config-bundle-export-hash rt)))
              0)
             ((string=? action "presets")
              (host-console-displayln (json->string (dynamic-config-presets-catalog-hash)))
              0)
             ((string=? action "plan-preset")
              (dynamic-config-load-dir! rt dir)
              (if (not (and (string? preset) (fx> (string-length preset) 0)))
                (begin
                  (host-console-displayln "ERROR: plan-preset requires --preset <id>")
                  2)
                (let* ((res (dynamic-config-plan-preset-hash rt preset))
                       (ok? (hash-get res "ok")))
                  (host-console-displayln (json->string res))
                  (if ok? 0 2))))
             ((string=? action "schema")
              (dynamic-config-load-dir! rt dir)
              (let ((dids (if dom (list dom) (dynamic-config-domain-ids rt))))
                (for-each
                  (lambda (d)
                    (host-console-displayln "[" d "] " (json->string (dynamic-config-domain-schema-hash rt d))))
                  dids))
              0)
             ((string=? action "explain")
              (dynamic-config-load-dir! rt dir)
              (let ((dids (if dom (list dom) (dynamic-config-domain-ids rt))))
                (for-each
                  (lambda (d)
                    (host-console-displayln "[" d "] " (json->string (dynamic-config-explain-domain-hash rt d))))
                  dids))
              0)
             ((string=? action "history")
              (dynamic-config-load-dir! rt dir)
              (let ((dids (if dom (list dom) (dynamic-config-domain-ids rt))))
                (for-each
                  (lambda (d)
                    (host-console-displayln "[" d "] " (json->string (dynamic-config-history-hash rt d))))
                  dids))
              0)
             ((string=? action "plan")
              (dynamic-config-load-dir! rt dir)
              (let ((payload (cond
                              ((string? patch-json) patch-json)
                              ((and (string? patch-file) (host-storage-file-exists? patch-file))
                               (host-storage-read-file-string patch-file))
                              (else #f))))
                (if (not payload)
                  (begin
                    (host-console-displayln "ERROR: plan requires --patch-json <JSON> or --patch-file <FILE>")
                    2)
                  (let* ((res (if dom
                                (dynamic-config-plan-json-hash rt dom payload)
                                (dynamic-config-plan-bundle-hash rt payload)))
                         (ok? (hash-get res "ok")))
                    (host-console-displayln (json->string res))
                    (if ok? 0 2)))))
             ((string=? action "reload")
              (dynamic-config-load-dir! rt dir)
              (let ((payload (cond
                              ((string? patch-json) patch-json)
                              ((and (string? patch-file) (host-storage-file-exists? patch-file))
                               (host-storage-read-file-string patch-file))
                              (else #f))))
                (if (or (not dom) (not payload))
                  (begin
                    (host-console-displayln "ERROR: reload requires --domain <id> and (--patch-json <JSON> | --patch-file <FILE>)")
                    2)
                  (let-values (((ok? gen info) (dynamic-config-reload-json! rt dom payload)))
                    (host-console-displayln (json->string (hash ("ok" ok?)
                                                   ("domain" (symbol->string dom))
                                                   ("active_gen" gen)
                                                   ("detail" (if ok? "json-swapped" info)))))
                    (if ok? 0 2)))))
             ((string=? action "rollback")
              (dynamic-config-load-dir! rt dir)
              (if (not dom)
                (begin
                  (host-console-displayln "ERROR: rollback requires --domain <id>")
                  2)
                (let-values (((ok? gen info) (dynamic-config-rollback! rt dom)))
                  (host-console-displayln (json->string (hash ("ok" ok?)
                                                 ("domain" (symbol->string dom))
                                                 ("active_gen" gen)
                                                 ("detail" (if ok? "rolled-back" info)))))
                  (if ok? 0 2))))
             ((string=? action "check")
              (with-catch
                (lambda (e)
                  (host-console-displayln "CONFIG_CHECK_FAIL: "
                             (call-with-output-string (lambda (p) (display-exception e p))))
                  2)
                (lambda ()
                  (let* ((entries (dynamic-config-parse-dir-interface dir))
                         (loaded  (dynamic-config-load-dir! rt dir)))
                    (host-console-displayln "CONFIG_CHECK_OK dir=" dir
                               " declared_domains=" (length entries)
                               " loaded_leaves=" loaded)
                    0))))
             (else
              (host-console-displayln "ERROR: unknown config action: " action)
              2))))))))
