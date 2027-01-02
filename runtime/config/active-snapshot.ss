;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   ActiveSnapshotStore
;;;
;;; Wait-free `:std/sync/atomic` hot-snapshot store and declarative domain
;;; accessors for `Runtime.config` (`serving`, `models`, `grammars`,
;;; `tile-catalog`, `epistemic-annihilation`, `dynamical-stability`, `headroom`).
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .has? object?)
        :tao3k/kontinuum/std/contracts/active-dynamic-config-capability
        :tao3k/kontinuum/profiles/config/objects
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-abliterated?)
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock HeadroomOverclockEngine.)
        "dynamic-config.ss")

(export
  (struct-out serve-config-snapshot)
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
  active-serve-kv-ring-low-ram-tokens)

;; Immutable tear-free single-snapshot bundle published via one acquire/release atomic box.
(defstruct serve-config-snapshot (rt gen proto desc) final: #t)

;; Wait-free tear-free `:std/sync/atomic` single-snapshot boxes refreshed on generation flip.
(def *active-serving-snapshot-ab*                (make-atomic-box #f))
(def *active-models-snapshot-ab*                 (make-atomic-box #f))
(def *active-grammars-snapshot-ab*               (make-atomic-box #f))
(def *active-tile-catalog-snapshot-ab*           (make-atomic-box #f))
(def *active-epistemic-annihilation-snapshot-ab* (make-atomic-box #f))
(def *active-dynamical-stability-snapshot-ab*    (make-atomic-box #f))
(def *active-headroom-snapshot-ab*               (make-atomic-box #f))
(def *active-serve-preset-ab*                    (make-atomic-box #f))
(def *serve-config-ticks-af*                     (make-atomic-fxbox 0))
(def *serve-config-stride-af*                    (make-atomic-fxbox 64))

;; Single-source canonical `(domain-id . atomic-box)` registry.
(def +hot-domain-boxes+
  (list (cons 'serving                *active-serving-snapshot-ab*)
        (cons 'models                 *active-models-snapshot-ab*)
        (cons 'grammars               *active-grammars-snapshot-ab*)
        (cons 'tile-catalog           *active-tile-catalog-snapshot-ab*)
        (cons 'epistemic-annihilation *active-epistemic-annihilation-snapshot-ab*)
        (cons 'dynamical-stability    *active-dynamical-stability-snapshot-ab*)
        (cons 'headroom               *active-headroom-snapshot-ab*)))

(def (%hot-box-for-domain domain-id)
  (case domain-id
    ((serving)                                   *active-serving-snapshot-ab*)
    ((models)                                    *active-models-snapshot-ab*)
    ((grammars)                                  *active-grammars-snapshot-ab*)
    ((tile-catalog operator-catalog)             *active-tile-catalog-snapshot-ab*)
    ((epistemic-annihilation annihilation-plane) *active-epistemic-annihilation-snapshot-ab*)
    ((dynamical-stability stability-governor)    *active-dynamical-stability-snapshot-ab*)
    ((headroom)                                  *active-headroom-snapshot-ab*)
    (else #f)))

(def (active-serve-dynamic-config-runtime)
  (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
    (or (and snap (serve-config-snapshot-rt snap))
        (active-dynamic-config-handle))))

(def (%refresh-serve-hot-caches! rt)
  (if rt
    (let ((dids (dynamic-config-domain-ids rt)))
      (for-each
        (lambda (entry)
          (let ((did (car entry))
                (ab  (cdr entry)))
            (when (memq did dids)
              (let* ((snap   (dynamic-config-active-snapshot rt did))
                     (bundle (make-serve-config-snapshot
                               rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
                (atomic-box-set! ab bundle (memory-order release))))))
        +hot-domain-boxes+)
      #t)
    (begin
      (for-each (lambda (entry) (atomic-box-set! (cdr entry) #f (memory-order release)))
                +hot-domain-boxes+)
      #f)))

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
      (begin (install-active-serve-dynamic-config! rt) (thunk))
      (install-active-serve-dynamic-config! prev))))

(def (active-serve-preset-id)
  (atomic-box-ref *active-serve-preset-ab* (memory-order acquire)))

(def (set-active-serve-preset-id! preset-id)
  (atomic-box-set! *active-serve-preset-ab*
                   (and (string? preset-id) (fx> (string-length preset-id) 0) preset-id)
                   (memory-order release))
  #t)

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
    (let lp ((xs +hot-domain-boxes+))
      (and (pair? xs)
           (let* ((did (caar xs))
                  (ab  (cdar xs)))
             (or (and (memq did dids)
                      (let ((snap (atomic-box-ref ab (memory-order acquire))))
                        (not (and snap
                                  (eq? (serve-config-snapshot-rt snap) rt)
                                  (fx= (dynamic-config-active-gen rt did)
                                       (serve-config-snapshot-gen snap))))))
                 (lp (cdr xs))))))))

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

;; Tear-free O(1) snapshot readers.
(def (active-serve-config-snapshot (domain-id 'serving))
  (let ((ab (%hot-box-for-domain domain-id)))
    (if ab
      (let ((snap (atomic-box-ref ab (memory-order acquire))))
        (if snap
          (values (serve-config-snapshot-gen snap)
                  (serve-config-snapshot-proto snap)
                  (serve-config-snapshot-desc snap))
          (values -1 #f #f)))
      (let ((rt (active-dynamic-config-handle)))
        (if rt
          (let ((s (dynamic-config-active-snapshot rt domain-id)))
            (values (vector-ref s 0) (vector-ref s 1) (vector-ref s 2)))
          (values -1 #f #f))))))

(def (active-serve-config-proto (domain-id 'serving))
  (let ((ab (%hot-box-for-domain domain-id)))
    (if ab
      (let ((snap (atomic-box-ref ab (memory-order acquire))))
        (and snap (serve-config-snapshot-proto snap)))
      (let ((rt (active-dynamic-config-handle)))
        (and rt (dynamic-config-active-proto rt domain-id))))))

(def (active-serve-config-desc (domain-id 'serving))
  (let ((ab (%hot-box-for-domain domain-id)))
    (if ab
      (let ((snap (atomic-box-ref ab (memory-order acquire))))
        (and snap (serve-config-snapshot-desc snap)))
      (let ((rt (active-dynamic-config-handle)))
        (and rt (dynamic-config-active-desc rt domain-id))))))

(def (active-serve-models-desc)                 (active-serve-config-desc 'models))
(def (active-serve-grammars-desc)               (active-serve-config-desc 'grammars))
(def (active-serve-tile-catalog-desc)           (active-serve-config-desc 'tile-catalog))
(def (active-serve-epistemic-annihilation-desc) (active-serve-config-desc 'epistemic-annihilation))
(def (active-serve-dynamical-stability-desc)    (active-serve-config-desc 'dynamical-stability))

(def (active-serve-headroom-proto)
  (or (active-serve-config-proto 'headroom) HeadroomOverclockEngine.))

;; Dynamical stability activation with explicit env override (`off|on|auto`).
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
         (if (or forced? (and auto? (%resolve-profile-abliterated? profile-ref))) #t #f))))))

;; -------------------------------------------------------------------------
;; Declarative Single-Line Domain Field Accessors
;; -------------------------------------------------------------------------
(def (%desc-get domain-id pred? getter fallback)
  (let ((d (active-serve-config-desc domain-id)))
    (if (pred? d) (getter d) fallback)))

(defsyntax (def-headroom-getter stx)
  (syntax-case stx ()
    ((_ name slot default-val)
     #'(def (name (fallback default-val))
         (let ((p (active-serve-headroom-proto)))
           (if (and (object? p) (.has? p slot)) (.@ p slot) fallback))))))

(def-headroom-getter active-headroom-moe-burst-normal            moe-burst-normal            16)
(def-headroom-getter active-headroom-moe-burst-warn              moe-burst-warn              10)
(def-headroom-getter active-headroom-prefill-cold-union-cap      prefill-cold-union-cap      8)
(def-headroom-getter active-headroom-think-min-bkl-residency-pct think-min-bkl-residency-pct 26)
(def-headroom-getter active-headroom-bkl-single-cb-min-cap-pct   bkl-single-cb-min-cap-pct   28)
(def-headroom-getter active-headroom-mtp-min-avail-mib           mtp-min-avail-mib           24576)
(def-headroom-getter active-headroom-mtp-rollout-cap             mtp-rollout-cap             3)

(def (active-headroom-unique-anchor-suffix-enabled? (fallback #t))
  (let ((p (active-serve-headroom-proto)))
    (if (and (object? p) (.has? p unique-anchor-suffix-enabled))
      (and (.@ p unique-anchor-suffix-enabled) #t)
      fallback)))

(def (active-tile-catalog-platform-id (fallback 'macos-apple-pro))
  (%desc-get 'tile-catalog tile-catalog-desc? tile-catalog-desc-target-platform-id fallback))
(def (active-tile-catalog-sram-ceiling-bytes (fallback 32768))
  (%desc-get 'tile-catalog tile-catalog-desc? tile-catalog-desc-max-sram-ceiling-bytes fallback))
(def (active-tile-catalog-bundle-dir (fallback ""))
  (%desc-get 'tile-catalog tile-catalog-desc? tile-catalog-desc-catalog-bundle-dir fallback))
(def (active-tile-catalog-drift-threshold-bps (fallback 11500))
  (%desc-get 'tile-catalog tile-catalog-desc? tile-catalog-desc-drift-threshold-bps fallback))
(def (active-tile-catalog-auto-persist? (fallback #t))
  (%desc-get 'tile-catalog tile-catalog-desc? tile-catalog-desc-auto-persist-cadence-promotions fallback))
(def (active-tile-catalog-calibration-factors (fallback '(1.0 1.0 1.0)))
  (%desc-get 'tile-catalog tile-catalog-desc?
             (lambda (d) (list (tile-catalog-desc-coalesced-narrow-factor d)
                               (tile-catalog-desc-zero-shift-factor d)
                               (tile-catalog-desc-fp32-epilogue-factor d)))
             fallback))

(def (active-grammar-max-lr-states (fallback 4096))
  (%desc-get 'grammars grammar-catalog-desc? grammar-catalog-desc-max-lr-states fallback))
(def (active-grammar-max-productions (fallback 1024))
  (%desc-get 'grammars grammar-catalog-desc? grammar-catalog-desc-max-productions fallback))
(def (active-grammar-max-compile-ms (fallback 50))
  (%desc-get 'grammars grammar-catalog-desc? grammar-catalog-desc-max-compile-ms fallback))
(def (active-grammar-min-seen-for-auto-synthesis (fallback 2))
  (%desc-get 'grammars grammar-catalog-desc? grammar-catalog-desc-min-seen-for-auto-synthesis fallback))
(def (active-grammar-cached-lr-step-max-us (fallback 50))
  (%desc-get 'grammars grammar-catalog-desc? grammar-catalog-desc-cached-lr-step-max-us fallback))
(def (active-grammar-meta-synthesis-enabled? (fallback #t))
  (%desc-get 'grammars grammar-catalog-desc? grammar-catalog-desc-allow-meta-grammar-synthesis fallback))

(def (active-serve-default-model-id (fallback "qwen4-35b-a3b-moe"))
  (%desc-get 'models model-catalog-desc? model-catalog-desc-default-model-id fallback))
(def (active-serve-model-profile-ids (fallback '(qwen4-35b-a3b-moe)))
  (%desc-get 'models model-catalog-desc? model-catalog-desc-active-profile-ids fallback))

(def (active-serve-default-max-tokens (fallback 32))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-max-gen-tokens fallback))
(def (active-serve-enable-thinking? (fallback #t))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-enable-thinking fallback))
(def (active-serve-thinking-mode (fallback 'exact-lossless))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-thinking-mode fallback))
(def (active-serve-think-min-budget (fallback 32))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-think-min-budget fallback))
(def (active-serve-think-stable-convergence-k (fallback 3))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-think-stable-convergence-k fallback))
(def (active-serve-thinking-max-tokens (fallback 256))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-thinking-max-tokens fallback))
(def (active-serve-answer-max-tokens (fallback 128))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-answer-max-tokens fallback))
(def (active-serve-fact-projection-mode (fallback 'dfa-constrained))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-fact-projection-mode fallback))
(def (active-serve-rewind-role-boundary? (fallback #t))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-rewind-role-boundary fallback))
(def (active-serve-gdn-snapshot-slots (fallback 4))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-gdn-snapshot-slots fallback))
(def (active-serve-context-max-tokens (fallback 10000000))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-context-max-tokens fallback))
(def (active-serve-max-completion-tokens (fallback 65536))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-max-completion-tokens fallback))
(def (active-serve-default-completion-tokens (fallback 16384))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-default-completion-tokens fallback))
(def (active-serve-kv-ring-max-tokens (fallback 32768))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-kv-ring-max-tokens fallback))
(def (active-serve-kv-ring-low-ram-tokens (fallback 8192))
  (%desc-get 'serving host-symbiotic-serving-desc? host-symbiotic-serving-desc-kv-ring-low-ram-tokens fallback))
