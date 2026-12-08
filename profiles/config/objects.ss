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

(import (only-in :clan/poo/object .def .o .@ .ref .slot? .all-slots .call object?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        "types.ss")

(export
  (struct-out host-symbiotic-serving-desc)
  HostSymbioticServingContract
  host-symbiotic-serving-proto->desc
  HostSymbioticServingJson
  HostSymbioticServingProfile.
  validate-host-symbiotic-serving-proto!
  ServingConfigDomain.
  HeadroomConfigDomain.
  ConcurrencyConfigDomain.
  DefaultConfigInterface.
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
   (bandwidth-cap-pct    :fixnum  ProtoInteger 75)
   (vsync-yield-us       :fixnum  ProtoInteger 200)
   (max-gen-tokens       :fixnum  ProtoInteger 20)
   ;; Ceiling XXVIII (M13-M16): Decoupled thinking/answer budgets, certified
   ;; fact projection mode, ChatML role-boundary enforcement, & multi-slot GDN pool.
   (enable-thinking      :boolean ProtoBool    #t)
   (thinking-max-tokens  :fixnum  ProtoInteger 256)
   (answer-max-tokens    :fixnum  ProtoInteger 128)
   (fact-projection-mode :symbol  ProtoSymbol  'dfa-constrained)
   (rewind-role-boundary :boolean ProtoBool    #t)
   (gdn-snapshot-slots   :fixnum  ProtoInteger 4)
   (k-max                :fixnum  ProtoInteger 8)
   (prompt-prefix        :string  ProtoString  "Concise verified reply:")))

(def (%certified-fact-projection-mode? m)
  (and (symbol? m)
       (or (eq? m 'dfa-constrained)
           (eq? m 'decision-head-sidecar)
           (eq? m 'tool-boundary))))

(def (validate-host-symbiotic-serving-proto! proto)
  (let ((sl (.@ proto slice-us))
        (tw (.@ proto max-tree-width))
        (pb (.@ proto policy-bits))
        (bw (.@ proto bandwidth-cap-pct))
        (vy (.@ proto vsync-yield-us))
        (mg (.@ proto max-gen-tokens))
        (et (.@ proto enable-thinking))
        (tm (.@ proto thinking-max-tokens))
        (am (.@ proto answer-max-tokens))
        (fm (.@ proto fact-projection-mode))
        (rb (.@ proto rewind-role-boundary))
        (gs (.@ proto gdn-snapshot-slots))
        (km (.@ proto k-max))
        (pf (.@ proto compute-wave-pacing))
        (ff (.@ proto format-prompt)))
    (unless (and (fixnum? sl) (fx>= sl 100) (fx<= sl 1500))
      (error "HostSymbioticServing: slice-us violates [100, 1500] us VSync budget" sl))
    (unless (and (fixnum? tw) (fx>= tw 1) (fx<= tw 16))
      (error "HostSymbioticServing: max-tree-width violates [1, 16] clamp" tw))
    (unless (and (fixnum? pb) (fx= pb 0))
      (error "HostSymbioticServing: policy-bits must be strictly 0" pb))
    (unless (and (fixnum? bw) (fx>= bw 10) (fx<= bw 100))
      (error "HostSymbioticServing: bandwidth-cap-pct violates [10, 100]" bw))
    (unless (and (fixnum? vy) (fx>= vy 0) (fx<= vy 5000))
      (error "HostSymbioticServing: vsync-yield-us violates [0, 5000]" vy))
    (unless (and (fixnum? mg) (fx>= mg 1) (fx<= mg 2048))
      (error "HostSymbioticServing: max-gen-tokens violates [1, 2048]" mg))
    (unless (boolean? et)
      (error "HostSymbioticServing: enable-thinking must be boolean (M16)" et))
    (unless (and (fixnum? am) (fx>= am 1) (fx<= am 2048))
      (error "HostSymbioticServing: answer-max-tokens violates [1, 2048] (M16)" am))
    (when et
      (unless (and (fixnum? tm) (fx>= tm 64) (fx<= tm 8192))
        (error "HostSymbioticServing: thinking-max-tokens violates [64, 8192] when enable-thinking=#t (M16)" tm)))
    (unless (and (fixnum? tm) (fx>= tm 0) (fx<= tm 8192))
      (error "HostSymbioticServing: thinking-max-tokens violates [0, 8192] (M16)" tm))
    (unless (or (%certified-fact-projection-mode? fm)
                (eq? fm 'disabled))
      (error "HostSymbioticServing: fact-projection-mode must be certified (dfa-constrained|decision-head-sidecar|tool-boundary|disabled) (M13)" fm))
    (unless (eq? rb #t)
      (error "HostSymbioticServing: rewind-role-boundary must be #t to prevent role-confusion hallucination (M14)" rb))
    (unless (and (fixnum? gs) (fx>= gs 1) (fx<= gs 32))
      (error "HostSymbioticServing: gdn-snapshot-slots violates [1, 32] multi-slot lineage pool bound (M15)" gs))
    (unless (and (fixnum? km) (fx>= km 1) (fx<= km 64))
      (error "HostSymbioticServing: k-max violates [1, 64]" km))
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
      (let ((base-y (.@ p vsync-yield-us))
            (bw-pct (.@ p bandwidth-cap-pct)))
        (cond
         ((fx> jitter-pct 15) (fx+ base-y 800))
         ((fx< bw-pct 60)     (fx+ base-y 300))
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
                                      (if (real? v) (inexact->exact (round (* v 1000))) v))))
                        (cons 'bw-cap-pct
                              (cons 'bandwidth-cap-pct #f)))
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

;; ── 3. Top-Level Declarative Configuration Interface Repository ──────────────
;; Users and downstream modules extend THIS POO prototype to add, alias, or
;; retire domains purely by declaring POO values.
(.def DefaultConfigInterface.
  serving:         ServingConfigDomain.
  headroom:        HeadroomConfigDomain.
  concurrency:     ConcurrencyConfigDomain.
  ;; Declarative domain-level migration example (renamed domain -> target domain):
  serving-policy:  (make-config-domain-alias 'serving "Consolidated into canonical `serving` domain")
  ;; Declarative retired domain tombstone example:
  static-beam:     (make-config-domain-retired "Replaced by VSync-bounded `serving` domain" 'serving))

(def (config-interface-domain-ids (iface DefaultConfigInterface.))
  (.all-slots iface))

;; Resolve a logical domain id through declarative `ConfigDomainAlias.` chains.
;; Returns `(values kind canonical-id entry notes)`:
;;   - `'active`  : `(values 'active canonical-id domain-obj alias-notes)`
;;   - `'retired` : `(values 'retired id retired-obj alias-notes)`
;;   - `'unknown` : `(values 'unknown id #f alias-notes)`
(def (resolve-config-domain-entry iface domain-id)
  (let lp ((cur domain-id) (hops 0) (notes '()))
    (cond
     ((fx> hops 8)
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
                (cons (string-append "domain-alias: " (symbol->string cur)
                                     " -> " (symbol->string tgt)
                                     " (" (.@ entry reason) ")")
                      notes))))
         ((config-domain-retired? entry)
          (values 'retired cur entry (reverse notes)))
         (else
          (values 'unknown cur #f (reverse notes)))))))))
