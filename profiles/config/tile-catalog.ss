;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Profiles.Config
;;; Feature:   TileCatalogConfigDomain
;;;
;;; Canonical L1 `json-proto` Crystallized Tile Operator Catalog & Solver
;;; Calibration Dynamic Configuration Domain (`tile-catalog:` in `Profiles.Config`).
;;;
;;; Governs crystallized Pareto operator bundles, three-factor tile solver
;;; calibrations, and autonomous Cadence Pareto-drift persistence strictly
;;; through Kontinuum's unified declarative configuration interface and
;;; four-layer boot precedence (`cli-env > config-dir > workload-preset > base-defaults`),
;;; eliminating bespoke entrypoint cold-mounts while enforcing cold-slot silicon
;;; boundaries, FNV-1a digest sealing, turn-pinned snapshots, and zero `eval`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutex, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        "types.ss")

(export
  (struct-out tile-catalog-desc)
  TileCatalogContract
  tile-catalog-proto->desc
  TileCatalogJson
  TileCatalogProfile.
  validate-tile-catalog-proto!
  TileCatalogConfigDomain.)

(def (%tc->flonum v) => :flonum
  (:- (if (flonum? v) v (exact->inexact v)) :flonum))

(define-proto-struct
  (tile-catalog-desc
   TileCatalogContract
   %tile-catalog-proto->desc-raw
   tao3k/kontinuum#tile-catalog-desc)
  ((profile-id                      :symbol  ProtoSymbol  'tile-catalog-default)
   ;; Cold hardware boundary slots (`hot-swappable? = #f`): immutable while GPU device & arenas live.
   (target-platform-id              :symbol  ProtoSymbol  'macos-apple-pro)
   (max-sram-ceiling-bytes          :fixnum  ProtoInteger 32768)
   ;; Hot-swappable crystallized bundle & calibrated solver parameters (turn-quiescent pinned!).
   (catalog-bundle-dir              :string  ProtoString  "")
   (coalesced-narrow-factor         :flonum  ProtoReal    1.0  %tc->flonum)
   (zero-shift-factor               :flonum  ProtoReal    1.0  %tc->flonum)
   (fp32-epilogue-factor            :flonum  ProtoReal    1.0  %tc->flonum)
   (drift-threshold-bps             :fixnum  ProtoInteger 11500)
   (auto-persist-cadence-promotions :boolean ProtoBool    #t)
   ;; Fail-closed formal safety invariants (MUST remain `#t`).
   (require-bundle-digest-seal      :boolean ProtoBool    #t)
   (turn-pin-catalog-snapshot       :boolean ProtoBool    #t)
   (zero-hot-path-eval              :boolean ProtoBool    #t)))

(def (%safe-nonempty-symbol? sym) => :boolean
  (if (and (symbol? sym)
           (let* ((s (symbol->string sym))
                  (n (string-length s)))
             (and (fx> n 0)
                  (fx<= n 128)
                  (let lp ((i 0))
                    (if (fx>= i n)
                      #t
                      (let ((c (char->integer (string-ref s i))))
                        (if (or (fx<= c 32) (fx>= c 127)
                                (fx= c 47) (fx= c 92))
                          #f
                          (lp (fx+ i 1)))))))))
    #t
    #f))

(def (%has-dotdot-segment? s) => :boolean
  (if (let ((n (string-length s)))
        (let lp ((i 0) (seg-start 0))
          (if (fx> i n)
            #f
            (if (or (fx= i n) (char=? (string-ref s i) #\/))
              (let ((seg-len (fx- i seg-start)))
                (if (and (fx= seg-len 2)
                         (char=? (string-ref s seg-start) #\.)
                         (char=? (string-ref s (fx+ seg-start 1)) #\.))
                  #t
                  (lp (fx+ i 1) (fx+ i 1))))
              (lp (fx+ i 1) seg-start)))))
    #t
    #f))

(def (%safe-catalog-dir-str? s) => :boolean
  (if (and (string? s)
           (fx<= (string-length s) 512)
           (let ((n (string-length s)))
             (let lp ((i 0))
               (if (fx>= i n)
                 #t
                 (let ((c (char->integer (string-ref s i))))
                   (if (or (fx< c 32) (fx= c 127) (fx= c 92))
                     #f
                     (lp (fx+ i 1)))))))
           (not (%has-dotdot-segment? s)))
    #t
    #f))

(def (%valid-cal-factor? v) => :boolean
  (and (real? v)
       (finite? v)
       (>= (exact->inexact v) 0.25)
       (<= (exact->inexact v) 4.0)))

(def (%str-prefix? (s : :string) (pfx : :string)) => :boolean
  (let ((n (string-length s))
        (m (string-length pfx)))
    (and (fx>= n m)
         (string=? (substring s 0 m) pfx))))

(def (%npu-platform-symbol? sym) => :boolean
  (if (and (symbol? sym)
           (let ((s (symbol->string sym)))
             (or (memq sym '(ascend-discrete-cube discrete-cube ascend-910b ascend-910c tpu-v5e xdna2))
                 (%str-prefix? s "ascend-")
                 (%str-prefix? s "npu-")
                 (%str-prefix? s "tpu-")
                 (%str-prefix? s "xdna"))))
    #t
    #f))

(def (%platform-max-sram-ceiling-bytes plat-id) => :fixnum
  (if (%npu-platform-symbol? plat-id) 524288 65536))

(def (validate-tile-catalog-proto! proto)
  (let ((prof-id (.@ proto profile-id))
        (plat-id (.@ proto target-platform-id))
        (sram-b  (.@ proto max-sram-ceiling-bytes))
        (bdir    (.@ proto catalog-bundle-dir))
        (cn-fac  (.@ proto coalesced-narrow-factor))
        (zs-fac  (.@ proto zero-shift-factor))
        (fp-fac  (.@ proto fp32-epilogue-factor))
        (dbps    (.@ proto drift-threshold-bps))
        (apers?  (.@ proto auto-persist-cadence-promotions))
        (seal?   (.@ proto require-bundle-digest-seal))
        (pin?    (.@ proto turn-pin-catalog-snapshot))
        (noev?   (.@ proto zero-hot-path-eval)))
    (unless (%safe-nonempty-symbol? prof-id)
      (error "TileCatalog: profile-id must be a safe non-empty symbol" prof-id))
    (unless (%safe-nonempty-symbol? plat-id)
      (error "TileCatalog: target-platform-id must be a safe non-empty symbol" plat-id))
    (let ((max-sram-hi (%platform-max-sram-ceiling-bytes plat-id)))
      (unless (and (fixnum? sram-b) (fx>= sram-b 8192) (fx<= sram-b max-sram-hi)
                   (fx= (fxmodulo sram-b 256) 0))
        (error "TileCatalog: max-sram-ceiling-bytes violates platform 256B-aligned hardware bound"
               plat-id sram-b max-sram-hi)))
    (unless (%safe-catalog-dir-str? bdir)
      (error "TileCatalog: catalog-bundle-dir must be a safe control-char-free path string" bdir))
    (unless (%valid-cal-factor? cn-fac)
      (error "TileCatalog: coalesced-narrow-factor violates [0.25, 4.0] calibration envelope" cn-fac))
    (unless (%valid-cal-factor? zs-fac)
      (error "TileCatalog: zero-shift-factor violates [0.25, 4.0] calibration envelope" zs-fac))
    (unless (%valid-cal-factor? fp-fac)
      (error "TileCatalog: fp32-epilogue-factor violates [0.25, 4.0] calibration envelope" fp-fac))
    (unless (and (fixnum? dbps) (fx>= dbps 10100) (fx<= dbps 30000))
      (error "TileCatalog: drift-threshold-bps violates [10100, 30000] normalized Pareto drift bound" dbps))
    (unless (boolean? apers?)
      (error "TileCatalog: auto-persist-cadence-promotions must be boolean" apers?))
    (unless (eq? seal? #t)
      (error "TileCatalog: require-bundle-digest-seal must remain #t (FNV-1a tamper-evident firewall)" seal?))
    (unless (eq? pin? #t)
      (error "TileCatalog: turn-pin-catalog-snapshot must remain #t (quiescent turn pinning)" pin?))
    (unless (eq? noev? #t)
      (error "TileCatalog: zero-hot-path-eval must remain #t (zero-eval catalog reconstruction)" noev?))
    proto))

(def (tile-catalog-proto->desc p) => tile-catalog-desc
  (validate-tile-catalog-proto! p)
  (%tile-catalog-proto->desc-raw p))

(def TileCatalogJson
  (json-proto TileCatalogContract "../inference/specs/tile-catalog-default.json"))

(.def (TileCatalogProfile. self [TileCatalogJson])
  .to-desc: (lambda () (tile-catalog-proto->desc self))
  .to-json: (lambda () (proto->json-hash TileCatalogContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(.def (TileCatalogConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'tile-catalog
  schema-version: 1
  contract:       TileCatalogContract
  base-proto:     TileCatalogProfile.
  validator:      tile-catalog-proto->desc
  cold-slots:     '(target-platform-id max-sram-ceiling-bytes)
  slot-aliases:   (list (cons 'bundle-dir
                              (cons 'catalog-bundle-dir #f))
                        (cons 'platform-id
                              (cons 'target-platform-id #f))
                        (cons 'pareto-drift-bps
                              (cons 'drift-threshold-bps #f)))
  retired-slots:  (list (cons 'static-entrypoint-cold-mount
                              (cons "Removed: configure crystallized operator catalogs declaratively via the Dynamic Configuration `tile-catalog` domain and four-layer boot precedence"
                                    'catalog-bundle-dir))
                        (cons 'unsealed-raw-eval-catalog
                              (cons "Removed: unsealed or eval-loaded operator catalogs are forbidden; FNV-1a bundle_digest verification is mandatory"
                                    'require-bundle-digest-seal))))
