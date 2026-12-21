;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Declarative Configuration Interface Repository
;;; (`Profiles.Config`, `profiles/config/objects.ss`):
;;;
;;; Maintained as the public POO prototype interface repository that users,
;;; machine overlays, and Evolution extend via native Gerbil POO inheritance
;;; (`(.def (MyConfigInterface. @ [DefaultConfigInterface.]) ...)`).
;;;
;;; Connects directly to Kontinuum's existing Plane-1 `json-proto` contracts
;;; (`HostSymbioticServingContract`, `HeadroomOverclockPresetContract`,
;;; `ConcurrencyPresetContract`) with ZERO duplicate schemas and declarative
;;; alias/tombstone migration values right inside the Interface.

(import (only-in :clan/poo/object .def .o .@ .ref .slot? .all-slots .call object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile list-model-profiles
                 model-profile-checkpoint-dir
                 model-profile-checkpoint-relpath)
        "types.ss"
        "dynamical-stability.ss"
        "grammar-catalog.ss"
        "tile-catalog.ss"
        "epistemic-annihilation.ss"
        "http-server.ss")

(export
  (struct-out host-symbiotic-serving-desc)
  HostSymbioticServingContract
  host-symbiotic-serving-proto->desc
  HostSymbioticServingJson
  HostSymbioticServingProfile.
  validate-host-symbiotic-serving-proto!
  (struct-out model-catalog-desc)
  ModelCatalogContract
  model-catalog-proto->desc
  ModelCatalogJson
  ModelCatalogProfile.
  validate-model-catalog-proto!
  model-catalog-checkpoint-dir-for-id
  model-catalog-default-checkpoint-dir
  model-catalog-checkpoint-relpath-for-id
  model-catalog-checkpoint-relpath-for-family
  ServingConfigDomain.
  HeadroomConfigDomain.
  ConcurrencyConfigDomain.
  ModelCatalogConfigDomain.
  (struct-out grammar-catalog-desc)
  GrammarCatalogContract
  grammar-catalog-proto->desc
  GrammarCatalogJson
  GrammarCatalogProfile.
  validate-grammar-catalog-proto!
  GrammarCatalogConfigDomain.
  (struct-out tile-catalog-desc)
  TileCatalogContract
  tile-catalog-proto->desc
  TileCatalogJson
  TileCatalogProfile.
  validate-tile-catalog-proto!
  TileCatalogConfigDomain.
  (struct-out epistemic-annihilation-desc)
  EpistemicAnnihilationContract
  epistemic-annihilation-proto->desc
  EpistemicAnnihilationJson
  EpistemicAnnihilationProfile.
  validate-epistemic-annihilation-proto!
  EpistemicAnnihilationConfigDomain.
  (struct-out dynamical-stability-desc)
  DynamicalStabilityContract
  dynamical-stability-proto->desc
  DynamicalStabilityJson
  DynamicalStabilityProfile.
  validate-dynamical-stability-proto!
  DynamicalStabilityConfigDomain.
  (struct-out http-server-config-desc)
  HttpServerConfigContract
  http-server-config-proto->desc
  HttpServerConfigProfile.
  validate-http-server-config-proto!
  http-server-config-bounds-valid?
  HttpServerConfigDomain.
  DefaultConfigInterface.
  certified-thinking-mode?
  certified-fact-projection-mode?
  safe-model-catalog-id-str?
  profile-id-list-unique?
  config-interface-domain-ids
  resolve-config-domain-entry)

;; ── 1. Canonical L1 `json-proto` Host-Symbiotic Serving Profile ──────────────

(define-proto-struct
  (host-symbiotic-serving-desc
   HostSymbioticServingContract
   %host-symbiotic-serving-proto->desc-raw
   tao3k/kontinuum#host-symbiotic-serving-desc)
  ((profile-id           :symbol  ProtoSymbol  'host-symbiotic-default)
   (slice-us             :fixnum  ProtoInteger 1200)
   (max-tree-width       :fixnum  ProtoInteger 8)
   (policy-bits          :fixnum  ProtoInteger 0)
   (host-share-pct    :fixnum  ProtoInteger 75)
   (vsync-yield-us       :fixnum  ProtoInteger 200)
   (max-gen-tokens       :fixnum  ProtoInteger 20)
   ;; Ceiling XXVIII (M13-M16): Decoupled thinking/answer budgets, certified
   ;; fact projection mode, ChatML role-boundary enforcement, & multi-slot GDN pool.
   (enable-thinking            :boolean ProtoBool    #t)
   (thinking-mode              :symbol  ProtoSymbol  'exact-lossless)
   (think-min-budget           :fixnum  ProtoInteger 32)
   (think-stable-convergence-k :fixnum  ProtoInteger 3)
   (thinking-max-tokens        :fixnum  ProtoInteger 256)
   (answer-max-tokens          :fixnum  ProtoInteger 128)
   (fact-projection-mode       :symbol  ProtoSymbol  'dfa-constrained)
   (rewind-role-boundary       :boolean ProtoBool    #t)
   (gdn-snapshot-slots         :fixnum  ProtoInteger 4)
   (k-max                      :fixnum  ProtoInteger 8)
   (context-max-tokens         :fixnum  ProtoInteger 10000000)
   (max-completion-tokens      :fixnum  ProtoInteger 65536)
   (default-completion-tokens  :fixnum  ProtoInteger 16384)
   (kv-ring-max-tokens         :fixnum  ProtoInteger 32768)
   (kv-ring-low-ram-tokens     :fixnum  ProtoInteger 8192)
   (prompt-prefix              :string  ProtoString  "Concise verified reply:")))

(def (certified-thinking-mode? m) => :boolean
  (and (symbol? m)
       (or (eq? m 'exact-lossless)
           (eq? m 'certified-shortcircuit))))

(def (certified-fact-projection-mode? m) => :boolean
  (and (symbol? m)
       (or (eq? m 'dfa-constrained)
           (eq? m 'decision-head)
           (eq? m 'tool-boundary))))

(def (validate-host-symbiotic-serving-proto! proto)
  (let ((sl (.@ proto slice-us))
        (tw (.@ proto max-tree-width))
        (pb (.@ proto policy-bits))
        (hs (.@ proto host-share-pct))
        (vy (.@ proto vsync-yield-us))
        (mg (.@ proto max-gen-tokens))
        (et (.@ proto enable-thinking))
        (tmd (.@ proto thinking-mode))
        (tmb (.@ proto think-min-budget))
        (tsk (.@ proto think-stable-convergence-k))
        (tm (.@ proto thinking-max-tokens))
        (am (.@ proto answer-max-tokens))
        (fm (.@ proto fact-projection-mode))
        (rb (.@ proto rewind-role-boundary))
        (gs (.@ proto gdn-snapshot-slots))
        (km (.@ proto k-max))
        (cm (.@ proto context-max-tokens))
        (mc (.@ proto max-completion-tokens))
        (dc (.@ proto default-completion-tokens))
        (kh (.@ proto kv-ring-max-tokens))
        (kl (.@ proto kv-ring-low-ram-tokens))
        (pf (.@ proto compute-wave-pacing))
        (ff (.@ proto format-prompt)))
    (unless (and (fixnum? sl) (fx>= sl 100) (fx<= sl 1500))
      (error "HostSymbioticServing: slice-us violates [100, 1500] us VSync budget" sl))
    (unless (and (fixnum? tw) (fx>= tw 1) (fx<= tw 16))
      (error "HostSymbioticServing: max-tree-width violates [1, 16] clamp" tw))
    (unless (and (fixnum? pb) (fx= pb 0))
      (error "HostSymbioticServing: policy-bits must be strictly 0" pb))
    (unless (and (fixnum? hs) (fx>= hs 10) (fx<= hs 100))
      (error "HostSymbioticServing: host-share-pct violates [10, 100]" hs))
    (unless (and (fixnum? vy) (fx>= vy 0) (fx<= vy 5000))
      (error "HostSymbioticServing: vsync-yield-us violates [0, 5000]" vy))
    (unless (and (fixnum? mg) (fx>= mg 1) (fx<= mg 2048))
      (error "HostSymbioticServing: max-gen-tokens violates [1, 2048]" mg))
    (unless (boolean? et)
      (error "HostSymbioticServing: enable-thinking must be boolean (M16)" et))
    (unless (certified-thinking-mode? tmd)
      (error "HostSymbioticServing: thinking-mode must be exact-lossless or certified-shortcircuit" tmd))
    (unless (and (fixnum? tmb) (fx>= tmb 32) (fx<= tmb 4096))
      (error "HostSymbioticServing: think-min-budget violates [32, 4096]" tmb))
    (unless (and (fixnum? tsk) (fx>= tsk 3) (fx<= tsk 16))
      (error "HostSymbioticServing: think-stable-convergence-k violates [3, 16]" tsk))
    (unless (and (fixnum? am) (fx>= am 1) (fx<= am 2048))
      (error "HostSymbioticServing: answer-max-tokens violates [1, 2048] (M16)" am))
    (when et
      (unless (and (fixnum? tm) (fx>= tm 64) (fx<= tm 8192))
        (error "HostSymbioticServing: thinking-max-tokens violates [64, 8192] when enable-thinking=#t (M16)" tm))
      (unless (fx<= tmb tm)
        (error "HostSymbioticServing: think-min-budget exceeds thinking-max-tokens"
               (list 'think-min-budget tmb 'thinking-max-tokens tm))))
    (unless (and (fixnum? tm) (fx>= tm 0) (fx<= tm 8192))
      (error "HostSymbioticServing: thinking-max-tokens violates [0, 8192] (M16)" tm))
    (unless (or (certified-fact-projection-mode? fm)
                (eq? fm 'disabled))
      (error "HostSymbioticServing: fact-projection-mode must be certified (dfa-constrained|decision-head|tool-boundary|disabled) (M13)" fm))
    (unless (eq? rb #t)
      (error "HostSymbioticServing: rewind-role-boundary must be #t to prevent role-confusion hallucination (M14)" rb))
    (unless (and (fixnum? gs) (fx>= gs 1) (fx<= gs 32))
      (error "HostSymbioticServing: gdn-snapshot-slots violates [1, 32] multi-slot lineage pool bound (M15)" gs))
    (unless (and (fixnum? km) (fx>= km 1) (fx<= km 64))
      (error "HostSymbioticServing: k-max violates [1, 64]" km))
    (unless (and (fixnum? cm) (fx>= cm 10000000) (fx<= cm 1000000000))
      (error "HostSymbioticServing: context-max-tokens violates [10000000, 1000000000] (10M..1000M ICS horizon)" cm))
    (unless (and (fixnum? mc) (fx>= mc 1024) (fx<= mc 1048576) (fx<= mc cm))
      (error "HostSymbioticServing: max-completion-tokens violates [1024, 1048576] <= context-max-tokens" mc))
    (unless (and (fixnum? dc) (fx>= dc 256) (fx<= dc mc))
      (error "HostSymbioticServing: default-completion-tokens violates [256, max-completion-tokens]" dc))
    (unless (and (fixnum? kl) (fx>= kl 2048) (fx<= kl 131072))
      (error "HostSymbioticServing: kv-ring-low-ram-tokens violates [2048, 131072]" kl))
    (unless (and (fixnum? kh) (fx>= kh kl) (fx<= kh 131072) (fx<= kh cm))
      (error "HostSymbioticServing: kv-ring-max-tokens violates [kv-ring-low-ram-tokens, 131072]" kh))
    (unless (procedure? pf)
      (error "HostSymbioticServing: compute-wave-pacing must be a procedure"))
    (unless (procedure? ff)
      (error "HostSymbioticServing: format-prompt must be a procedure"))
    (let ((paced  (pf proto 5))
          (sample (ff proto "SMOKE" "ping")))
      (unless (and (fixnum? paced) (fx>= paced 0))
        (error "HostSymbioticServing: compute-wave-pacing returned invalid fixnum" paced))
      (unless (and (string? sample) (fx> (string-length sample) 0))
        (error "HostSymbioticServing: format-prompt returned invalid string" sample)))
    proto))

(def (host-symbiotic-serving-proto->desc p) => host-symbiotic-serving-desc
  (validate-host-symbiotic-serving-proto! p)
  (%host-symbiotic-serving-proto->desc-raw p))

(def HostSymbioticServingJson
  (json-proto HostSymbioticServingContract "../inference/specs/host-symbiotic-serving-default.json"))

(.def (HostSymbioticServingProfile. self [HostSymbioticServingJson])
  .to-desc: (lambda () (host-symbiotic-serving-proto->desc self))
  .to-json: (lambda () (proto->json-hash HostSymbioticServingContract self))
  .extend:  (lambda (layer) (proto-compose layer self))
  compute-wave-pacing:
    (lambda (p jitter-pct)
      (unless (and (fixnum? jitter-pct) (fx>= jitter-pct 0))
        (error "HostSymbioticServing: jitter-pct must be a non-negative fixnum" jitter-pct))
      (let ((base-y (.@ p vsync-yield-us))
            (share-pct (.@ p host-share-pct)))
        (cond
         ((fx> jitter-pct 15) (fx+ base-y 800))
         ((fx< share-pct 60)     (fx+ base-y 300))
         (else                base-y))))
  format-prompt:
    (lambda (p ep-id core-q)
      (string-append (.@ p prompt-prefix) " [" ep-id "] " core-q)))

;; ── 2. Declarative Open Config Domains (with Value-Driven Aliases & Tombstones) ─

(.def (ServingConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'serving
  schema-version: 3
  contract:       HostSymbioticServingContract
  base-proto:     HostSymbioticServingProfile.
  validator:      host-symbiotic-serving-proto->desc
  cold-slots:     '(policy-bits)
  ;; Declarative value-based slot migration (old key -> new key + optional transform):
  slot-aliases:   (list (cons 'slice-ms
                              (cons 'slice-us
                                    (lambda (v)
                                      (if (and (real? v) (finite? v))
                                        (inexact->exact (round (* v 1000)))
                                        v))))
                        (cons 'share-pct
                              (cons 'host-share-pct #f)))
  ;; Declarative slot tombstones (fail-closed diagnostic, never silently dropped):
  retired-slots:  (list (cons 'unbounded-beam-width
                              (cons "Removed: unbounded beams violate macOS 120Hz VSync budget"
                                    'max-tree-width))
                        (cons 'raw-in-think-inject
                              (cons "Removed (M14): raw in-<think> updates cause role-confusion hallucination; use ChatML role boundary"
                                    'rewind-role-boundary))))

(.def (HeadroomConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'headroom
  schema-version: 1
  contract:       HeadroomOverclockPresetContract
  base-proto:     HeadroomOverclockEngine.
  validator:      validate-headroom-overclock-preset!
  cold-slots:     '(rolling-cold-layers)
  slot-aliases:   '()
  retired-slots:  '())

(.def (ConcurrencyConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'concurrency
  schema-version: 1
  contract:       ConcurrencyPresetContract
  base-proto:     ConcurrencyDefaultProfile.
  validator:      concurrency-preset-proto->desc
  cold-slots:     '(pool-workers)
  slot-aliases:   '()
  retired-slots:  '())

;; ── 2b. Canonical L1 `json-proto` Model Catalog Profile & Domain ─────────────
;; Unifies model profile loading directly inside `Profiles.Config` so serving
;; gateways and operators manage active models through the exact same
;; Dynamic Configuration interface (`models` domain) with cold-slot weight safety.

(define-proto-struct
  (model-catalog-desc
   ModelCatalogContract
   %model-catalog-proto->desc-raw
   tao3k/kontinuum#model-catalog-desc)
  ((profile-id                 :symbol  ProtoSymbol          'model-catalog-default)
   (default-model-id           :string  ProtoNonEmptyString  "qwen4-35b-a3b-moe")
   (active-profile-ids         :list    (ProtoList ProtoSymbol) '(qwen4-35b-a3b-moe))
   (fallback-profile-id        :symbol  ProtoSymbol          'qwen4-35b-a3b-moe)
   (max-active-models          :fixnum  ProtoInteger         4)
   (allow-dynamic-profile-load :boolean ProtoBool            #t)
   (routing-policy             :symbol  ProtoSymbol          'profile-match)
   ;; Cold slots (`hot-swappable? = #f`): immutable while weight slabs / KV arenas are pinned.
   (pinned-weight-dtype        :symbol  ProtoSymbol          'q4-k-m)
   (weight-arena-mode          :symbol  ProtoSymbol          'uma-pinned)
   (kv-page-layout             :symbol  ProtoSymbol          'emmu-paged)))

(def (safe-model-catalog-id-str? s) => :boolean
  (if (and (string? s) (fx> (string-length s) 0) (fx<= (string-length s) 128))
    (let ((n (string-length s)))
      (if (let lp ((i 0))
            (if (fx>= i n)
              #t
              (let ((c (char->integer (string-ref s i))))
                (if (or (fx< c 32) (fx= c 127))
                  #f
                  (lp (fx+ i 1))))))
        #t
        #f))
    #f))

(def (profile-id-list-unique? syms) => :boolean
  (if (let lp ((xs syms) (seen '()))
        (cond
         ((null? xs) #t)
         ((memq (car xs) seen) #f)
         (else (lp (cdr xs) (cons (car xs) seen)))))
    #t
    #f))

(def (validate-model-catalog-proto! proto)
  (let ((def-id   (.@ proto default-model-id))
        (act-ids  (.@ proto active-profile-ids))
        (fb-id    (.@ proto fallback-profile-id))
        (max-m    (.@ proto max-active-models))
        (dyn?     (.@ proto allow-dynamic-profile-load))
        (rpol     (.@ proto routing-policy))
        (wdtype   (.@ proto pinned-weight-dtype))
        (warena   (.@ proto weight-arena-mode))
        (kvlay    (.@ proto kv-page-layout)))
    (unless (safe-model-catalog-id-str? def-id)
      (error "ModelCatalog: default-model-id must be a safe non-empty string" def-id))
    (unless (and (fixnum? max-m) (fx>= max-m 1) (fx<= max-m 16))
      (error "ModelCatalog: max-active-models violates [1, 16] bound" max-m))
    (unless (and (list? act-ids) (pair? act-ids) (fx<= (length act-ids) max-m))
      (error "ModelCatalog: active-profile-ids must be non-empty and <= max-active-models"
             (list 'active-profile-ids act-ids 'max-active-models max-m)))
    (unless (profile-id-list-unique? act-ids)
      (error "ModelCatalog: active-profile-ids must not contain duplicates" act-ids))
    (for-each
      (lambda (pid)
        (unless (and (symbol? pid) (resolve-model-profile pid))
          (error "ModelCatalog: unknown profile-id not registered in ModelProfileCatalog"
                 (list 'profile-id pid 'supported (list-model-profiles)))))
      act-ids)
    (unless (and (symbol? fb-id) (resolve-model-profile fb-id))
      (error "ModelCatalog: fallback-profile-id not registered in ModelProfileCatalog" fb-id))
    (let ((def-sym (string->symbol def-id)))
      (unless (or (memq def-sym act-ids) (resolve-model-profile def-sym))
        (error "ModelCatalog: default-model-id must match an active or registered model profile"
               (list 'default-model-id def-id 'active-profile-ids act-ids))))
    (unless (boolean? dyn?)
      (error "ModelCatalog: allow-dynamic-profile-load must be boolean" dyn?))
    (unless (memq rpol '(profile-match default-fallback least-loaded))
      (error "ModelCatalog: unsupported routing-policy" rpol))
    (unless (memq wdtype '(f16 bf16 q8-0 q4-k-m mxfp4 ptq1))
      (error "ModelCatalog: unsupported pinned-weight-dtype" wdtype))
    (unless (memq warena '(uma-pinned paged-slab disaggregated))
      (error "ModelCatalog: unsupported weight-arena-mode" warena))
    (unless (memq kvlay '(emmu-paged hybrid-gdn mla-latent))
      (error "ModelCatalog: unsupported kv-page-layout" kvlay))
    proto))

(def (model-catalog-proto->desc p) => model-catalog-desc
  (validate-model-catalog-proto! p)
  (%model-catalog-proto->desc-raw p))

(def (model-catalog-checkpoint-dir-for-id mid) => :string
  (let* ((s    (if (symbol? mid) (symbol->string mid) (if (string? mid) mid "")))
         (prof (and (fx> (string-length s) 0)
                    (resolve-model-profile (string->symbol s))))
         (cdir (and prof (model-profile-checkpoint-dir prof))))
    (or cdir s)))

(def (model-catalog-default-checkpoint-dir (catalog-proto : :t := ModelCatalogProfile.)) => :string
  (model-catalog-checkpoint-dir-for-id (.@ catalog-proto default-model-id)))

(def (model-catalog-checkpoint-relpath-for-id mid)
  (let* ((s    (if (symbol? mid) (symbol->string mid) (if (string? mid) mid "")))
         (prof (and (fx> (string-length s) 0)
                    (resolve-model-profile (string->symbol s)))))
    (and prof (model-profile-checkpoint-relpath prof))))

(def (model-catalog-checkpoint-relpath-for-family (prefix : :string) (catalog-proto : :t := ModelCatalogProfile.))
  (let* ((act (if (and (object? catalog-proto) (.slot? catalog-proto 'active-profile-ids))
                (.@ catalog-proto active-profile-ids)
                '()))
         (hit (let lp ((xs act))
                (cond
                  ((null? xs) #f)
                  ((and (symbol? (car xs))
                        (string-prefix? prefix (symbol->string (car xs))))
                   (car xs))
                  (else (lp (cdr xs)))))))
    (and hit (model-catalog-checkpoint-relpath-for-id hit))))

(def ModelCatalogJson
  (json-proto ModelCatalogContract "../inference/specs/model-catalog-default.json"))

(.def (ModelCatalogProfile. self [ModelCatalogJson])
  .to-desc: (lambda () (model-catalog-proto->desc self))
  .to-json: (lambda () (proto->json-hash ModelCatalogContract self))
  .extend:  (lambda (layer) (proto-compose layer self))
  resolve-target-profile:
    (lambda (p requested-id)
      (let* ((req-sym (cond
                       ((symbol? requested-id) requested-id)
                       ((and (string? requested-id) (fx> (string-length requested-id) 0))
                        (string->symbol requested-id))
                       (else (string->symbol (.@ p default-model-id)))))
             (active  (.@ p active-profile-ids)))
        (cond
         ((memq req-sym active) req-sym)
         ((eq? (.@ p routing-policy) 'default-fallback)
          (string->symbol (.@ p default-model-id)))
         (else (.@ p fallback-profile-id))))))

(.def (ModelCatalogConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'models
  schema-version: 1
  contract:       ModelCatalogContract
  base-proto:     ModelCatalogProfile.
  validator:      model-catalog-proto->desc
  cold-slots:     '(pinned-weight-dtype weight-arena-mode kv-page-layout)
  ;; Declarative migration aliases bridging vLLM / SGLang serving flags into Kontinuum POO slots.
  slot-aliases:   (list (cons 'served-model-name
                              (cons 'default-model-id #f))
                        (cons 'served-models
                              (cons 'active-profile-ids
                                    (lambda (v)
                                      (cond
                                       ((list? v) v)
                                       ((string? v) (list v))
                                       (else v)))))
                        (cons 'max-loaded-models
                              (cons 'max-active-models #f)))
  ;; Fail-closed tombstones for legacy static/hardcoded model tables.
  retired-slots:  (list (cons 'hardcoded-qwen-pair
                              (cons "Removed: serving gateway model catalog is driven dynamically by ModelCatalogConfigDomain"
                                    'active-profile-ids))
                        (cons 'static-cli-model-flag
                              (cons "Removed: configure served models declaratively in the Dynamic Configuration `models` domain"
                                    'default-model-id))))

;; ── 3. Top-Level Declarative Configuration Interface Repository ──────────────
;; Users and downstream modules extend THIS POO prototype to add, alias, or
;; retire domains purely by declaring POO values.
(.def DefaultConfigInterface.
  serving:               ServingConfigDomain.
  headroom:              HeadroomConfigDomain.
  concurrency:           ConcurrencyConfigDomain.
  models:                ModelCatalogConfigDomain.
  grammars:              GrammarCatalogConfigDomain.
  tile-catalog:          TileCatalogConfigDomain.
  epistemic-annihilation: EpistemicAnnihilationConfigDomain.
  dynamical-stability:   DynamicalStabilityConfigDomain.
  http-server:           HttpServerConfigDomain.
  ;; Declarative domain-level migrations (renamed domain -> target domain):
  http-transport:        (make-config-domain-alias 'http-server "Consolidated into canonical `http-server` domain")
  serving-policy:        (make-config-domain-alias 'serving "Consolidated into canonical `serving` domain")
  model-catalog:         (make-config-domain-alias 'models "Consolidated into canonical `models` domain")
  grammar-catalog:       (make-config-domain-alias 'grammars "Consolidated into canonical `grammars` domain")
  operator-catalog:      (make-config-domain-alias 'tile-catalog "Consolidated into canonical `tile-catalog` domain")
  annihilation-plane:    (make-config-domain-alias 'epistemic-annihilation "Consolidated into canonical `epistemic-annihilation` domain")
  stability-governor:    (make-config-domain-alias 'dynamical-stability "Consolidated into canonical `dynamical-stability` domain")
  ;; Declarative retired domain tombstones:
  static-beam:           (make-config-domain-retired "Replaced by VSync-bounded `serving` domain" 'serving)
  hardcoded-model-table: (make-config-domain-retired "Replaced by Profile-driven `models` domain" 'models)
  regex-dfa-grammar:     (make-config-domain-retired "Replaced by gerbil-parser `grammars` domain" 'grammars)
  static-tile-mount:     (make-config-domain-retired "Replaced by four-layer governed `tile-catalog` domain" 'tile-catalog)
  naive-fixed-skip-plane: (make-config-domain-retired "Replaced by formally-guarded `epistemic-annihilation` domain" 'epistemic-annihilation)
  static-dry-sampler:    (make-config-domain-retired "Replaced by phase-space `dynamical-stability` domain (ADS-1..9)" 'dynamical-stability))

(def (config-interface-domain-ids (iface DefaultConfigInterface.))
  (.all-slots iface))

;; Resolve a logical domain id through declarative `ConfigDomainAlias.` chains.
;; Returns `(values kind canonical-id entry notes)`:
;;   - `'active`  : `(values 'active canonical-id domain-obj alias-notes)`
;;   - `'retired` : `(values 'retired id retired-obj alias-notes)`
;;   - `'unknown` : `(values 'unknown id #f alias-notes)`
(def (resolve-config-domain-entry iface domain-id)
  (unless (object? iface)
    (error "Profiles.Config: iface must be a POO object" iface))
  (unless (symbol? domain-id)
    (error "Profiles.Config: domain-id must be a symbol" domain-id))
  (let lp ((cur domain-id) (hops 0) (visited '()) (notes '()))
    (cond
     ((or (fx> hops 8) (memq cur visited))
      (error "Profiles.Config: cyclic ConfigDomainAlias chain" domain-id))
     ((not (.slot? iface cur))
      (values 'unknown cur #f (reverse notes)))
     (else
      (let ((entry (.ref iface cur)))
        (cond
         ((config-domain-active? entry)
          (values 'active cur entry (reverse notes)))
         ((config-domain-alias? entry)
          (let ((tgt (.@ entry target)))
            (lp tgt (fx+ hops 1)
                (cons cur visited)
                (cons (string-append "domain-alias: " (symbol->string cur)
                                     " -> " (symbol->string tgt)
                                     " (" (.@ entry reason) ")")
                      notes))))
         ((config-domain-retired? entry)
          (values 'retired cur entry (reverse notes)))
         (else
          (values 'unknown cur #f (reverse notes)))))))))

(for-each force-object
          (list HostSymbioticServingProfile.
                ModelCatalogProfile.
                ServingConfigDomain.
                HeadroomConfigDomain.
                ConcurrencyConfigDomain.
                ModelCatalogConfigDomain.
                DynamicalStabilityProfile.
                DynamicalStabilityConfigDomain.
                HttpServerConfigProfile.
                HttpServerConfigDomain.
                DefaultConfigInterface.))
