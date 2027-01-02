;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Declarative POO Profile for Single-Backbone IDWR (`OpenJev-4B`)
;;; (`profiles/inference/openjev-compact.ss`, REQ-IDWR-1..5, ADR-0013; migrated
;;; to canonical Plane-1 L1 `json-proto` prototypes in `ADR-0138`, `REQ-JPROTO-9`):
;;;   - Shares 100% of Qwen4 BPE tokens and `hybrid_ssm.c` hybrid GDN + GQA
;;;     operators with `Qwen4-35B-A3B` (`0` re-tokenization,
;;;     `0` extra foreign encoder stacks).
;;;   - All 5 POO prototypes are embedded at compile time from zero-digit L1 JSON
;;;     files under `./specs/*.json` and composed via ordinary POO prototype
;;;     inheritance (`@ [ChildJson Parent.]`), so absent JSON keys inherit intact.

(import (only-in :clan/poo/object .def .@ .slot? object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 make-plan-op
                 emit-plan-bytecode
                 +scratch-x+
                 +scratch-xb+
                 +scratch-none+
                 +plan-layer-per-iter+
                 +plan-op-set-interact-decide+
                 +plan-flag-audit-0ulp-ok+))

(export DecisionRouterTransportContract
        OpenJevDecisionProfileContract
        DecisionRouterTransportPolicy.
        EnsembleDecisionRouterPolicy.
        OpenJev4bDecisionProfile.
        OpenJev4bQ4DecisionProfile.
        OpenJev4bQ2tDecisionProfile.
        openjev-transport-policy-valid?
        validate-openjev-transport-policy!
        openjev-decision-profile-valid?
        validate-openjev-decision-profile!
        openjev-q2t-admissible?
        openjev-profile-for-quant
        openjev-select-decision-profile
        openjev-4b-decision-plan-program)

(declare (block) (standard-bindings) (extended-bindings))

(def DecisionRouterTransportContract
  (ProtoRecord
    (list
      (list 'mode                    (ProtoSymbolEnum '(single-host-unified ensemble-rpc-op16)) 'single-host-unified)
      (list 'rpc-opcode              ProtoInteger 0)
      (list 'openjev-quant           (ProtoSymbolEnum '(mxfp4 q4_0 q2t)) 'mxfp4)
      (list 'shared-tokenizer?       ProtoBool    #t)
      (list 'extra-encoder-stacks    ProtoInteger 0)
      (list 'tau-escape-milli        ProtoInteger 550)
      (list 'tau-up-milli            ProtoInteger 750)
      (list 'tau-down-milli          ProtoInteger 550)
      (list 'max-brier-delta-milli   ProtoInteger 15)
      (list 'early-exit-layer        ProtoInteger 20)
      (list 'early-exit-tau-milli    ProtoInteger 880)
      (list 'early-exit-margin-milli ProtoInteger 250)
      (list 'prefetch-risk-tau-milli ProtoInteger 600)
      (list 'max-prefetch-mb         ProtoInteger 512)
      (list 'lambda-fault            ProtoReal    1.0)
      (list 'lambda-burn             ProtoReal    0.25))))

(def OpenJevDecisionProfileContract
  (ProtoRecord
    (list
      (list 'profile-id              ProtoSymbol  'openjev-4b-decision)
      (list 'family                  ProtoSymbol  'qwen4-hybrid-decision)
      (list 'state-kind              (ProtoSymbolEnum '(ssm-snapshot paged-kv mla-latent)) 'ssm-snapshot)
      (list 'decoupled-ssm?          ProtoBool    #t)
      (list 'ssm-slot-bytes          ProtoInteger 4194304)
      (list 'kv-block-bytes          ProtoInteger 65536)
      (list 'n-layers                ProtoInteger 32)
      (list 'hidden-dim              ProtoInteger 2560)
      (list 'set-dim                 ProtoInteger 512)
      (list 'set-layers              ProtoInteger 2)
      (list 'set-heads               ProtoInteger 8)
      (list 'ffn-dim                 ProtoInteger 2048)
      (list 'weight-dtype            (ProtoSymbolEnum '(mxfp4 q4_0 q2t)) 'mxfp4)
      (list 'head-weight-dtype       (ProtoSymbolEnum '(f16 bf16 f32)) 'f16)
      (list 'prefix-publish-policy   ProtoSymbol  'exact-boundary)
      (list 'tier3-cartridge-mode    ProtoSymbol  'none)
      (list 'default-spec-window     ProtoInteger 0)
      (list 'default-prefill-chunk   ProtoInteger 512)
      (list 'tokenizer-shared        ProtoSymbol  'qwen4-bpe-shared)
      (list 'max-options             ProtoInteger 20)
      (list 'option-persist-kv?      ProtoBool    #f)
      (list 'writeback-bytes         ProtoInteger 96)
      (list 'early-exit-layer        ProtoInteger 20)
      (list 'emmu-adaptive-custody?  ProtoBool    #t)
      (list 'checkpoint-dir          ProtoString  "openjev-4b")
      (list 'checkpoint-file         ProtoString  "backbone-mxfp4.gguf")
      (list 'decision-head-file      ProtoString  "decision_head.safetensors")
      (list 'dflash-dir              ProtoString  ""))))

;; Unified POO deployment topology & calibration policy (default: single-host).
;; Note: `rpc-opcode` is absent from `decision-router-single-host.json` (no slot defined).
(def DecisionRouterSingleHostJson
  (json-proto DecisionRouterTransportContract "./specs/decision-router-single-host.json"))
(def DecisionRouterTransportPolicy. DecisionRouterSingleHostJson)

;; Deferred multi-node Ensemble override (swaps ONLY transport mode + rpc-opcode).
(def DecisionRouterEnsembleJson
  (json-proto DecisionRouterTransportContract "./specs/decision-router-ensemble.json"))
(.def (EnsembleDecisionRouterPolicy. @ [DecisionRouterEnsembleJson DecisionRouterTransportPolicy.]))

;; Canonical single-backbone `OpenJev-4B` (hybrid GDN + GQA) POO ModelProfile.
(def OpenJevDecisionMxfpJson
  (json-proto OpenJevDecisionProfileContract "./specs/openjev-decision-mxfp.json"))
(def OpenJev4bDecisionProfile. OpenJevDecisionMxfpJson)

;; Certified `Q4_0` baseline profile (2.383 GB, 0.00 mB Brier baseline).
(def OpenJevDecisionQfourJson
  (json-proto OpenJevDecisionProfileContract "./specs/openjev-decision-qfour.json"))
(.def (OpenJev4bQ4DecisionProfile. @ [OpenJevDecisionQfourJson OpenJev4bDecisionProfile.]))

;; Optional low-bit `Q2T` profile — admitted ONLY when Brier delta <= 0.015 (REQ-IDWR-5).
(def OpenJevDecisionQtwoJson
  (json-proto OpenJevDecisionProfileContract "./specs/openjev-decision-qtwo.json"))
(.def (OpenJev4bQ2tDecisionProfile. @ [OpenJevDecisionQtwoJson OpenJev4bDecisionProfile.]))

;; O(1) eq? symbol sets & canonical profile LUT (zero-alloc dispatch).
(def +openjev-quant-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'mxfp4 #t)
    (hash-put! ht 'q4_0 #t)
    (hash-put! ht 'q2t #t)
    ht))

(def +openjev-head-dtype-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'f16 #t)
    (hash-put! ht 'bf16 #t)
    (hash-put! ht 'f32 #t)
    ht))

(def +openjev-profile-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'mxfp4 OpenJev4bDecisionProfile.)
    (hash-put! ht 'q4_0  OpenJev4bQ4DecisionProfile.)
    (hash-put! ht 'q2t   OpenJev4bQ2tDecisionProfile.)
    ht))

(def (%openjev-has-slots? obj slots) => :boolean
  (if (let lp ((xs slots))
        (cond
          ((null? xs) #t)
          ((.slot? obj (car xs)) (lp (cdr xs)))
          (else #f)))
    #t
    #f))

(def +openjev-transport-required-slots+
  '(mode openjev-quant shared-tokenizer? extra-encoder-stacks
    tau-escape-milli tau-up-milli tau-down-milli max-brier-delta-milli
    early-exit-layer early-exit-tau-milli early-exit-margin-milli
    prefetch-risk-tau-milli max-prefetch-mb lambda-fault lambda-burn))

(def +openjev-profile-required-slots+
  '(profile-id family state-kind decoupled-ssm? ssm-slot-bytes kv-block-bytes
    n-layers hidden-dim set-dim set-layers set-heads ffn-dim weight-dtype
    head-weight-dtype prefix-publish-policy tier3-cartridge-mode
    default-spec-window default-prefill-chunk tokenizer-shared max-options
    option-persist-kv? writeback-bytes early-exit-layer emmu-adaptive-custody?))

;; Cross-field transport & calibration invariant validator (REQ-IDWR-1..5).
(def (openjev-transport-policy-valid? p) => :boolean
  (if (and (object? p)
           (%openjev-has-slots? p +openjev-transport-required-slots+)
           (let ((mode   (.@ p mode))
                 (quant  (.@ p openjev-quant))
                 (sh-tok (.@ p shared-tokenizer?))
                 (extra  (.@ p extra-encoder-stacks))
                 (t-esc  (.@ p tau-escape-milli))
                 (t-up   (.@ p tau-up-milli))
                 (t-dn   (.@ p tau-down-milli))
                 (brier  (.@ p max-brier-delta-milli))
                 (ee-l   (.@ p early-exit-layer))
                 (ee-t   (.@ p early-exit-tau-milli))
                 (ee-m   (.@ p early-exit-margin-milli))
                 (pf-t   (.@ p prefetch-risk-tau-milli))
                 (pf-mb  (.@ p max-prefetch-mb))
                 (lf     (.@ p lambda-fault))
                 (lb     (.@ p lambda-burn)))
             (and (or (and (eq? mode 'single-host-unified)
                           (not (.slot? p 'rpc-opcode)))
                      (and (eq? mode 'ensemble-rpc-op16)
                           (.slot? p 'rpc-opcode)
                           (fixnum? (.@ p rpc-opcode))
                           (fx> (.@ p rpc-opcode) 0)))
                  (symbol? quant) (hash-key? +openjev-quant-set+ quant)
                  (eq? sh-tok #t)
                  (fixnum? extra) (fx= extra 0)
                  (fixnum? t-esc) (fx> t-esc 0) (fx<= t-esc 1000)
                  (fixnum? t-dn)  (fx> t-dn 0)  (fx<= t-dn 1000)
                  (fixnum? t-up)  (fx>= t-up t-dn) (fx<= t-up 1000)
                  (fixnum? brier) (fx> brier 0) (fx<= brier 50)
                  (fixnum? ee-l)  (fx> ee-l 0)
                  (fixnum? ee-t)  (fx> ee-t 0)  (fx<= ee-t 1000)
                  (fixnum? ee-m)  (fx> ee-m 0)  (fx<= ee-m 1000)
                  (fixnum? pf-t)  (fx> pf-t 0)  (fx<= pf-t 1000)
                  (fixnum? pf-mb) (fx> pf-mb 0)
                  (real? lf) (finite? lf) (> lf 0)
                  (real? lb) (finite? lb) (> lb 0))))
    #t
    #f))

(def (validate-openjev-transport-policy! p) => :boolean
  (unless (openjev-transport-policy-valid? p)
    (error "validate-openjev-transport-policy!: invalid OpenJev transport policy" p))
  #t)

;; Cross-field decision profile invariant validator (single-backbone, zero option KV persistence).
(def (openjev-decision-profile-valid? p) => :boolean
  (if (and (object? p)
           (%openjev-has-slots? p +openjev-profile-required-slots+)
           (let ((nl    (.@ p n-layers))
                 (hd    (.@ p hidden-dim))
                 (sd    (.@ p set-dim))
                 (sl    (.@ p set-layers))
                 (sh    (.@ p set-heads))
                 (ffn   (.@ p ffn-dim))
                 (wd    (.@ p weight-dtype))
                 (hwd   (.@ p head-weight-dtype))
                 (mopt  (.@ p max-options))
                 (wb    (.@ p writeback-bytes))
                 (ee-l  (.@ p early-exit-layer)))
             (and (symbol? (.@ p profile-id))
                  (eq? (.@ p family) 'qwen4-hybrid-decision)
                  (eq? (.@ p state-kind) 'ssm-snapshot)
                  (eq? (.@ p decoupled-ssm?) #t)
                  (fixnum? (.@ p ssm-slot-bytes)) (fx> (.@ p ssm-slot-bytes) 0)
                  (fixnum? (.@ p kv-block-bytes)) (fx> (.@ p kv-block-bytes) 0)
                  (fixnum? nl) (fx> nl 0)
                  (fixnum? hd) (fx> hd 0)
                  (fixnum? sd) (fx> sd 0)
                  (fixnum? sl) (fx> sl 0)
                  (fixnum? sh) (fx> sh 0)
                  (fx= (fxremainder sd sh) 0)
                  (fixnum? ffn) (fx> ffn 0)
                  (symbol? wd) (hash-key? +openjev-quant-set+ wd)
                  (symbol? hwd) (hash-key? +openjev-head-dtype-set+ hwd)
                  (eq? (.@ p tokenizer-shared) 'qwen4-bpe-shared)
                  (fixnum? mopt) (fx>= mopt 2) (fx<= mopt 20)
                  (eq? (.@ p option-persist-kv?) #f)
                  (fixnum? wb) (fx> wb 0)
                  (fixnum? ee-l) (fx> ee-l 0) (fx< ee-l nl)
                  (boolean? (.@ p emmu-adaptive-custody?)))))
    #t
    #f))

(def (validate-openjev-decision-profile! p) => :boolean
  (unless (openjev-decision-profile-valid? p)
    (error "validate-openjev-decision-profile!: invalid OpenJev decision profile" p))
  #t)

;; REQ-IDWR-5 fail-closed Q2T admission gate: Brier delta MUST be in `[0, max-brier-delta-milli]`.
(def (openjev-q2t-admissible? (brier-delta-milli : :fixnum)
                              (policy : :t := DecisionRouterTransportPolicy.)) => :boolean
  (if (and (openjev-transport-policy-valid? policy)
           (fx>= brier-delta-milli 0)
           (fx<= brier-delta-milli (:- (.@ policy max-brier-delta-milli) :fixnum)))
    #t
    #f))

;; O(1) eq? lookup of canonical OpenJev-4B profile by quantization symbol (`'mxfp4 | 'q4_0 | 'q2t`).
(def (openjev-profile-for-quant quant)
  (if (symbol? quant)
    (hash-get +openjev-profile-lut+ quant)
    #f))

;; Fail-closed profile selector: admits `'q2t` ONLY when `openjev-q2t-admissible?` holds.
(def (openjev-select-decision-profile (quant : :symbol)
                                      (brier-delta-milli : :fixnum := 0)
                                      (policy : :t := DecisionRouterTransportPolicy.))
  (let ((prof (openjev-profile-for-quant quant)))
    (unless prof
      (error "openjev-select-decision-profile: unsupported quantization" quant))
    (when (and (eq? quant 'q2t)
               (not (openjev-q2t-admissible? brier-delta-milli policy)))
      (error "openjev-select-decision-profile: Q2T rejected by REQ-IDWR-5 Brier gate"
             brier-delta-milli))
    prof))

(def (%emit-openjev-plan-program (num-options : :fixnum) (dim : :fixnum))
  (let ((ops (list (make-plan-op
                     +plan-op-set-interact-decide+
                     +scratch-x+
                     +scratch-none+
                     +scratch-xb+
                     +plan-flag-audit-0ulp-ok+
                     +plan-layer-per-iter+
                     num-options
                     dim))))
    (emit-plan-bytecode ops 1 'decode 1 #t 0 'qwen4-hybrid-decision 'metal)))

;; Immutable pre-compiled canonical plan-bytecode LUT keyed by `(num-options << 16) | dim`
;; (read-only after load time for lock-free multicore safety).
(def +openjev-plan-bytecode-lut+
  (let ((ht (make-hash-table-eqv)))
    (for-each
      (lambda (pair)
        (let ((nopt (car pair)) (dim (cdr pair)))
          (hash-put! ht (fx+ (fxarithmetic-shift-left nopt 16) dim)
                     (%emit-openjev-plan-program nopt dim))))
      '((2 . 16) (12 . 256) (20 . 512) (20 . 4096)))
    ht))

;; Emit a certified 0-ULP `Plan Bytecode` tail instruction for `OP_SET_INTERACT_DECIDE`.
;; Validates BOTH `num-options in [2, 20]` and `dim in [16, 4096]` aligned to 16;
;; hits O(1) immutable pre-compiled LUT for canonical shapes without runtime mutation.
(def (openjev-4b-decision-plan-program (num-options : :fixnum := 12)
                                       (dim : :fixnum := 256))
  (when (or (fx< num-options 2) (fx> num-options 20))
    (error "OpenJev-4B num-options out of [2, 20] bounds" num-options))
  (when (or (fx< dim 16) (fx> dim 4096) (not (fx= (fxremainder dim 16) 0)))
    (error "OpenJev-4B dim must be a multiple of 16 in [16, 4096]" dim))
  (let ((key (fx+ (fxarithmetic-shift-left num-options 16) dim)))
    (or (hash-get +openjev-plan-bytecode-lut+ key)
        (%emit-openjev-plan-program num-options dim))))

(for-each force-object
  (list DecisionRouterTransportPolicy.
        EnsembleDecisionRouterPolicy.
        OpenJev4bDecisionProfile.
        OpenJev4bQ4DecisionProfile.
        OpenJev4bQ2tDecisionProfile.))

(validate-openjev-transport-policy! DecisionRouterTransportPolicy.)
(validate-openjev-transport-policy! EnsembleDecisionRouterPolicy.)
(validate-openjev-decision-profile! OpenJev4bDecisionProfile.)
(validate-openjev-decision-profile! OpenJev4bQ4DecisionProfile.)
(validate-openjev-decision-profile! OpenJev4bQ2tDecisionProfile.)
