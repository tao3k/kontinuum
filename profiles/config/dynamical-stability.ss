;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Profiles.Config
;;; Feature:   DynamicalStabilityConfigDomain
;;;
;;; Canonical L1 `json-proto` Dynamical Stability Governor Dynamic Configuration
;;; Domain (`dynamical-stability:` in `Profiles.Config`, `ADS-1..ADS-8`).
;;;
;;; Governs opt-in phase-space dynamical stability for abliterated/uncensored
;;; models (`enabled: #f` by default -> strictly zero overhead on standard models)
;;; with fail-closed admissibility inequalities, zero hardcoded magic constants,
;;; and declarative retired-slot tombstones for legacy static anti-loop hacks.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO upward `runtime/` imports,
;;; ZERO raw mutex, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        "types.ss")

(export
  (struct-out dynamical-stability-desc)
  DynamicalStabilityContract
  dynamical-stability-proto->desc
  DynamicalStabilityJson
  DynamicalStabilityProfile.
  validate-dynamical-stability-proto!
  DynamicalStabilityConfigDomain.)

(define-proto-struct
  (dynamical-stability-desc
   DynamicalStabilityContract
   %dynamical-stability-proto->desc-raw
   tao3k/kontinuum#dynamical-stability-desc)
  ((policy-id            :symbol  ProtoSymbol  'dynamical-stability-default)
   ;; Opt-in gate: `#f` by default guarantees zero runtime overhead on standard models,
   ;; while `auto-enable-abliterated: #t` activates automatically for uncensored/abliterated
   ;; `Profiles.Inference` checkpoints (governable live via Dynamic Config, zero CLI flags).
   (enabled                 :boolean ProtoBool    #f)
   (auto-enable-abliterated :boolean ProtoBool    #t)
   ;; ADS-1: Two-sided strict GDN contraction band `0 < rho-min < rho-max < 1024` (Q10)
   (rho-min-q10          :fixnum  ProtoInteger 64)
   (rho-max-q10          :fixnum  ProtoInteger 992)
   ;; ADS-1: Post-Norm RMS floor & finite gain^2 ceiling
   (post-norm-eps-floor  :fixnum  ProtoInteger 1)
   (max-gain-sq-cap      :fixnum  ProtoInteger 64)
   ;; ADS-2a: Single-pass observer overhead cap `(0, 5]` percent
   (max-observer-pct     :fixnum  ProtoInteger 2)
   ;; ADS-2b: Scale-invariant centered relative recurrence ratio `(0, 100)` percent
   (loop-ratio-pct       :fixnum  ProtoInteger 45)
   (min-period-run       :fixnum  ProtoInteger 2)
   ;; ADS-3: Rolling-tail novelty window `W_rec > 0`
   (rolling-tail-window  :fixnum  ProtoInteger 16)
   ;; ADS-5a: Strictly decreasing termination-measure ceilings
   (max-escapes          :fixnum  ProtoInteger 3)
   (max-loop-periods     :fixnum  ProtoInteger 3)
   (max-total-steps      :fixnum  ProtoInteger 4096)
   ;; ADS-2b: Positive healthy calibration floor `d_base > 0`
   (d-base-healthy-floor      :fixnum  ProtoInteger 32)
   ;; SB-34b: Declarative `Runtime.DynamicalStability` CJK feature policy
   (cjk-stability-enabled     :boolean ProtoBool    #t)
   (cjk-tail-window           :fixnum  ProtoInteger 256)
   (cjk-short-max-period      :fixnum  ProtoInteger 8)
   (cjk-long-max-period       :fixnum  ProtoInteger 96)
   (cjk-clause-max-period     :fixnum  ProtoInteger 48)
   (cjk-clause-min-span       :fixnum  ProtoInteger 16)
   (cjk-density-threshold-pct :fixnum  ProtoInteger 25)))

(def (validate-dynamical-stability-proto! proto)
  (let ((pid   (.@ proto policy-id))
        (en    (.@ proto enabled))
        (aen   (.@ proto auto-enable-abliterated))
        (rmin  (.@ proto rho-min-q10))
        (rmax  (.@ proto rho-max-q10))
        (eps   (.@ proto post-norm-eps-floor))
        (gcap  (.@ proto max-gain-sq-cap))
        (mop   (.@ proto max-observer-pct))
        (lrp   (.@ proto loop-ratio-pct))
        (mpr   (.@ proto min-period-run))
        (rtw   (.@ proto rolling-tail-window))
        (mesc  (.@ proto max-escapes))
        (mlp   (.@ proto max-loop-periods))
        (mts   (.@ proto max-total-steps))
        (dbf   (.@ proto d-base-healthy-floor))
        (cjke  (.@ proto cjk-stability-enabled))
        (ctw   (.@ proto cjk-tail-window))
        (csp   (.@ proto cjk-short-max-period))
        (clp   (.@ proto cjk-long-max-period))
        (ccp   (.@ proto cjk-clause-max-period))
        (cms   (.@ proto cjk-clause-min-span))
        (cdp   (.@ proto cjk-density-threshold-pct)))
    (unless (symbol? pid)
      (error "DynamicalStability: policy-id must be a symbol" pid))
    (unless (boolean? en)
      (error "DynamicalStability: enabled must be boolean" en))
    (unless (boolean? aen)
      (error "DynamicalStability: auto-enable-abliterated must be boolean" aen))
    (unless (and (fixnum? rmin) (fixnum? rmax)
                 (fx> rmin 0) (fx< rmin rmax) (fx< rmax 1024))
      (error "DynamicalStability: violates ADS-1 strict two-sided GDN band 0 < rho-min < rho-max < 1024"
             (list rmin rmax)))
    (unless (and (fixnum? eps) (fx> eps 0))
      (error "DynamicalStability: post-norm-eps-floor must be > 0 (ADS-1)" eps))
    (unless (and (fixnum? gcap) (fx> gcap 0) (fx<= gcap 4096))
      (error "DynamicalStability: max-gain-sq-cap violates (0, 4096] (ADS-1)" gcap))
    (unless (and (fixnum? mop) (fx> mop 0) (fx<= mop 5))
      (error "DynamicalStability: max-observer-pct violates (0, 5] single-pass cap (ADS-2a)" mop))
    (unless (and (fixnum? lrp) (fx> lrp 0) (fx< lrp 100))
      (error "DynamicalStability: loop-ratio-pct violates (0, 100) relative threshold (ADS-2b)" lrp))
    (unless (and (fixnum? mpr) (fx>= mpr 2) (fx<= mpr 16))
      (error "DynamicalStability: min-period-run violates [2, 16]" mpr))
    (unless (and (fixnum? rtw) (fx>= rtw 2) (fx<= rtw 256))
      (error "DynamicalStability: rolling-tail-window violates [2, 256] (ADS-3)" rtw))
    (unless (and (fixnum? mesc) (fx>= mesc 1) (fx<= mesc 32))
      (error "DynamicalStability: max-escapes violates [1, 32] (ADS-5a)" mesc))
    (unless (and (fixnum? mlp) (fx>= mlp 1) (fx<= mlp 32))
      (error "DynamicalStability: max-loop-periods violates [1, 32] (ADS-5a)" mlp))
    (unless (and (fixnum? mts) (fx>= mts 1) (fx<= mts 65536))
      (error "DynamicalStability: max-total-steps violates [1, 65536] (ADS-5a)" mts))
    (unless (and (fixnum? dbf) (fx>= dbf 1) (fx<= dbf 256))
      (error "DynamicalStability: d-base-healthy-floor violates [1, 256] (ADS-2b)" dbf))
    (unless (boolean? cjke)
      (error "DynamicalStability: cjk-stability-enabled must be boolean (SB-34b)" cjke))
    (unless (and (fixnum? ctw) (fx>= ctw 32) (fx<= ctw 512))
      (error "DynamicalStability: cjk-tail-window violates [32, 512] (SB-34b)" ctw))
    (unless (and (fixnum? csp) (fixnum? ccp) (fixnum? clp)
                 (fx>= csp 1) (fx< csp ccp) (fx<= ccp clp)
                 (fx>= ctw (fx* 2 clp)))
      (error "DynamicalStability: violates SB-34b band hierarchy 1 <= short < clause <= long and tail >= 2*long"
             (list ctw csp ccp clp)))
    (unless (and (fixnum? cms) (fx>= cms 12) (fx<= cms 64))
      (error "DynamicalStability: cjk-clause-min-span violates [12, 64] (SB-34b)" cms))
    (unless (and (fixnum? cdp) (fx>= cdp 1) (fx<= cdp 100))
      (error "DynamicalStability: cjk-density-threshold-pct violates [1, 100] (SB-34b)" cdp))
    proto))

(def (dynamical-stability-proto->desc p) => dynamical-stability-desc
  (validate-dynamical-stability-proto! p)
  (%dynamical-stability-proto->desc-raw p))

(def DynamicalStabilityJson
  (json-proto DynamicalStabilityContract "../inference/specs/dynamical-stability-default.json"))

(.def (DynamicalStabilityProfile. self [DynamicalStabilityJson])
  .to-desc: (lambda () (dynamical-stability-proto->desc self))
  .to-json: (lambda () (proto->json-hash DynamicalStabilityContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(.def (DynamicalStabilityConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'dynamical-stability
  schema-version: 1
  contract:       DynamicalStabilityContract
  base-proto:     DynamicalStabilityProfile.
  validator:      dynamical-stability-proto->desc
  cold-slots:     '()
  slot-aliases:   (list (cons 'abliterated-governor-enabled (cons 'enabled #f))
                        (cons 'rolling-window               (cons 'rolling-tail-window #f)))
  retired-slots:  (list (cons 'static-repetition-penalty
                              (cons "Removed (ADS-8): static global repetition penalties corrupt legal code identifiers and break 0-ULP"
                                    'loop-ratio-pct))
                        (cons 'hardcoded-two-zone-novelty
                              (cons "Removed (ADS-3): replaced by open-world N-stratum novelty-conservation policy"
                                    'rolling-tail-window))))
