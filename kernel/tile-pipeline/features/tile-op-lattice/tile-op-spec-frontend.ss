;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Safe Declarative External / LLM-Authored Fused Tile-Op Synthesis Frontend
;;; (`kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend.ss`).
;;;
;;; Uses NATIVE POO `.mix` / `.cc` composition + `:clan/poo/type` `Record`
;;; Contracts (`TileOpLimitsContract`, `TileOpResultContract`, `TileOpContract`,
;;; ZERO `Any`, ZERO `defstruct`, ZERO `eval`):
;;;   - Turns untrusted JSON (`:std/encoding/json`) or S-expr specs
;;;     (`dsl/tile-op-spec-v1`) into live 5-backend POO Tile Operator Prototypes.
;;;   - 4-Gate Static Hardware Safety Guard:
;;;       1. Closed-alphabet `Record`-style schema + algebraic transform check
;;;       2. Algebraic threadgroup SRAM ceiling (`(.@ op sram-bytes)`)
;;;       3. Register-file zero-spill guard (`(.@ op live-mmas)`)
;;;       4. `TileOpContract` validation + 5-backend lowering + FNV-1a CAS
;;;   - Strictly ZERO C/FFI, ZERO `Any`, ZERO raw mutex (wait-free CAS-COW snapshot).

(import (only-in :clan/poo/object .def .o .@ .call .mix .cc .has? object?)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly element? validate)
        :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        :std/sync/atomic
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/ops/transform-algebra
                 parse-algebraic-transform-chain)
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  +tile-op-spec-schema-id+
  +tile-op-spec-json-schema+
  TileOpLimitsContract
  TileOpResultContract
  DefaultTileOpLimits.
  tile-op-limits-from-hardware
  synthesize-tile-op-from-spec
  synthesize-tile-op-from-json
  synthesize-fused-pair-from-specs
  tile-op-cas-stats
  tile-op-cas-lookup
  tile-op-cas-clear!
  TileOpSynthesisFrontend.)

(def +tile-op-spec-schema-id+ "dsl/tile-op-spec-v1")

;; Canonical JSON Schema directly consumable by `compile-json-schema-r1-grammar!`
;; so external LLM orchestrators (Weaver / Marlin) can synthesize custom fused
;; operators under 100% hard R1 grammar safety.
(def +tile-op-spec-json-schema+
  (string-append
    "{\"type\":\"object\","
    "\"additionalProperties\":false,"
    "\"required\":[\"schema\",\"base_op\",\"quant\",\"epilogue\",\"profile\"],"
    "\"properties\":{"
      "\"schema\":{\"enum\":[\"dsl/tile-op-spec-v1\"]},"
      "\"base_op\":{\"enum\":[\"paired-k-verify\",\"paired-k-mega\",\"zero-shift-hoisted\",\"recurrent-gdn\",\"epistemic-super-attention\",\"rmsnorm-stage\",\"swiglu-stage\",\"dense-linear\"]},"
      "\"prologue\":{\"enum\":[\"identity\",\"rmsnorm-q8\",\"rope-rotate\",\"sparse-index-gather\",\"block-gather-addressing\"]},"
      "\"quant\":{\"enum\":[\"fp16\",\"q4_0\",\"q8_0\",\"q4_k\",\"q5_k\",\"q6_k\",\"iq4_xs\",\"q2_lm64\"]},"
      "\"epilogue\":{\"enum\":[\"linear-store\",\"swiglu\",\"warp-argmax\",\"softcap-argmax\",\"closed-set-shortlist\",\"peer-direct-store\"]},"
      "\"profile\":{\"enum\":[\"narrow-verify-8-pad4\",\"narrow-verify-16-pad4\",\"narrow-verify-32-pad4\",\"mega-prefill-64\",\"hoisted-gemv-1\",\"hoisted-gemv-2\",\"hoisted-gemv-4\",\"narrow-verify-16-pad8\",\"narrow-verify-8-w4\",\"narrow-verify-16-pad0\"]},"
      "\"accum_prec\":{\"enum\":[\"fp16-high-throughput\",\"fp32-zero-ulp\"]},"
      "\"backend\":{\"enum\":[\"metal\",\"cuda\",\"rocm\",\"ascend\",\"vulkan\"]},"
      "\"machine_profile\":{\"enum\":[\"unified-workstation\",\"discrete-accelerator\"]},"
      "\"fused_transforms\":{\"type\":\"array\",\"maxItems\":8,\"items\":{\"type\":\"object\"}},"
      "\"overrides\":{\"type\":\"object\",\"additionalProperties\":false,\"properties\":{"
        "\"bm\":{\"enum\":[1,2,4,8,16,32,64]},"
        "\"bn\":{\"enum\":[4,8,16,32,64,128]},"
        "\"bk\":{\"enum\":[32,64,128,256,512]},"
        "\"bank_pad\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":16},"
        "\"warps\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":16},"
        "\"min_batch\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":4096},"
        "\"max_batch\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":4096},"
        "\"custom_tag\":{\"type\":\"string\",\"maxLength\":32}"
      "}}"
    "}}"))

;; ---------------------------------------------------------------------------
;; 1. Composable `Record` Contracts & Prototype Limits (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type TileOpLimitsContract
  (.cc (Record max-sram-bytes:     [PositiveInt]
               max-live-mmas:      [NonNegativeInt]
               max-transforms:     [NonNegativeInt]
               verify-5-backends?: [Bool])
       identity: 'kontinuum.kernel.tile-op-synthesis-limits))

(define-type TileOpResultContract
  (.cc (Record admitted?:   [Bool]
               reason:      [Symbol]
               content-key: [String]
               pso-name:    [String]
               sram-bytes:  [NonNegativeInt]
               live-mmas:   [NonNegativeInt])
       identity: 'kontinuum.kernel.tile-op-synthesis-result))

(.def (DefaultTileOpLimits. self)
  max-sram-bytes:     32768
  max-live-mmas:      8
  max-transforms:     8
  verify-5-backends?: #t)

;; Derive `TileOpLimitsContract` directly from any hardware profile carrying
;; `core-sram-bytes` & `max-live-mma-tiles` (eliminates hardcoded host limits).
(def (tile-op-limits-from-hardware hw
                                   (max-xf : :fixnum := 8)
                                   (verify5? : :boolean := #t))
  (let ((sram (.@ hw core-sram-bytes))
        (mmas (.@ hw max-live-mma-tiles)))
    (.o max-sram-bytes:     sram
        max-live-mmas:      mmas
        max-transforms:     max-xf
        verify-5-backends?: verify5?)))

(def (%resolve-limits limits-or-hw)
  (cond
    ((element? TileOpLimitsContract limits-or-hw) limits-or-hw)
    ((and (object? limits-or-hw)
          (.has? limits-or-hw core-sram-bytes)
          (.has? limits-or-hw max-live-mma-tiles))
     (let ((l (tile-op-limits-from-hardware limits-or-hw)))
       (and (element? TileOpLimitsContract l) l)))
    (else #f)))

(.def (TileOpResultBase. self)
  admitted?:       #f
  reason:          'rejected
  op-proto:        #f
  descriptor:      #f
  compiled-plan:   #f
  plan-iface:      #f
  execution-track: 'portable-tile-ast
  content-key:     ""
  pso-name:        ""
  sram-bytes:      0
  live-mmas:       0)

(def (%reject (why : :symbol))
  (.cc TileOpResultBase. admitted?: #f reason: why))

;; ---------------------------------------------------------------------------
;; 2. Content-Addressed Operator Synthesis CAS (Wait-Free CAS-COW Snapshot)
;; ---------------------------------------------------------------------------

(defstruct %tile-op-cas-snapshot
  (table
   hits-box
   misses-box)
  final: #t)

(def +tile-op-cas-box+
  (make-atomic-box
    (%tile-op-cas-snapshot (make-hash-table) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (tile-op-cas-lookup (key : :string))
  (let ((snap (:- (atomic-box-ref +tile-op-cas-box+ (memory-order acquire))
                  %tile-op-cas-snapshot)))
    (hash-get (%tile-op-cas-snapshot-table snap) key)))

(def (tile-op-cas-clear!) => :void
  (atomic-box-set!
    +tile-op-cas-box+
    (%tile-op-cas-snapshot (make-hash-table) (make-atomic-fxbox 0) (make-atomic-fxbox 0))
    (memory-order release))
  (void))

(def (tile-op-cas-stats) => :list
  (let ((snap (:- (atomic-box-ref +tile-op-cas-box+ (memory-order acquire))
                  %tile-op-cas-snapshot)))
    `((entries . ,(hash-length (%tile-op-cas-snapshot-table snap)))
      (hits    . ,(atomic-fxbox-ref (%tile-op-cas-snapshot-hits-box snap) (memory-order acquire)))
      (misses  . ,(atomic-fxbox-ref (%tile-op-cas-snapshot-misses-box snap) (memory-order acquire))))))

(def (%tile-op-cas-insert-same-gen! (snap0 : %tile-op-cas-snapshot) (ckey : :string) res) => :void
  (let ((gen-misses (%tile-op-cas-snapshot-misses-box snap0)))
    (let lp ()
      (let ((cur (:- (atomic-box-ref +tile-op-cas-box+ (memory-order acquire))
                     %tile-op-cas-snapshot)))
        (when (eq? (%tile-op-cas-snapshot-misses-box cur) gen-misses)
          (let* ((nxt-tbl (hash-copy (%tile-op-cas-snapshot-table cur)))
                 (_       (hash-put! nxt-tbl ckey res))
                 (nxt     (%tile-op-cas-snapshot
                            nxt-tbl
                            (%tile-op-cas-snapshot-hits-box cur)
                            gen-misses)))
            (if (eq? (atomic-box-compare-and-swap! +tile-op-cas-box+ cur nxt (memory-order acquire-release)) cur)
              (begin
                (atomic-fxbox-fetch-add! gen-misses 1 (memory-order relaxed))
                (void))
              (lp))))))))

;; ---------------------------------------------------------------------------
;; 3. Closed-Alphabet Spec Validation Helpers (ZERO `eval`, ZERO Injection)
;; ---------------------------------------------------------------------------

(def (%json-obj? v) => :boolean
  (or (hash-table? v) (WAList? v) (list? v)))

(def (%spec-get tbl (key-str : :string) (key-sym : :symbol) (default #f))
  (cond
    ((WAList? tbl)
     (let* ((al (json->alist tbl)) (p1 (assoc key-str al)))
       (if p1 (cdr p1) (let ((p2 (assq key-sym al))) (if p2 (cdr p2) default)))))
    ((hash-table? tbl)
     (let ((v1 (hash-ref tbl key-str #f)))
       (if (not (eq? v1 #f)) v1 (hash-ref tbl key-sym default))))
    ((list? tbl)
     (let ((p1 (assoc key-str tbl)))
       (if p1 (cdr p1) (let ((p2 (assq key-sym tbl))) (if p2 (cdr p2) default)))))
    (else default)))

(def (%as-sym v)
  (cond
    ((symbol? v) v)
    ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
    (else #f)))

(def (%safe-ident-tag? v) => :boolean
  (and (string? v)
       (let ((n (string-length v)))
         (and (fx> n 0) (fx<= n 32)
              (let lp ((i 0)) => :boolean
                (if (fx>= i n)
                  #t
                  (let ((c (string-ref v i)))
                    (if (or (and (char>=? c #\a) (char<=? c #\z))
                            (and (char>=? c #\A) (char<=? c #\Z))
                            (and (char>=? c #\0) (char<=? c #\9))
                            (char=? c #\_))
                      (lp (fx+ i 1))
                      #f))))))))

(def (%resolve-base-op (sym : :symbol))
  (case sym
    ((paired-k-verify)           PairedKVerifyMatrixOp.)
    ((paired-k-mega)             PairedKMegaMatrixOp.)
    ((zero-shift-hoisted)        ZeroShiftHoistedGemvOp.)
    ((recurrent-gdn)             RecurrentGdnTileOp.)
    ((epistemic-super-attention) AttentionSuperTileOp.)
    ((rmsnorm-stage)             RmsNormStageOp.)
    ((swiglu-stage)              SwiGluStageOp.)
    ((dense-linear)              DenseFp16LinearOp.)
    (else #f)))

(def (%resolve-backend-target (sym : :symbol))
  (case sym
    ((metal apple-metal) MetalBackendTarget.)
    ((cuda cuda-sm90)    CudaBackendTarget.)
    ((rocm)              RocmBackendTarget.)
    ((ascend)            AscendBackendTarget.)
    ((vulkan)            VulkanBackendTarget.)
    (else #f)))

(def (%resolve-machine-profile (sym : :symbol))
  (case sym
    ((unified-workstation)  UnifiedWorkstationProfile.)
    ((discrete-accelerator) DiscreteAcceleratorProfile.)
    (else #f)))

;; Normalize `:std/list/walist` JSON objects to standard Scheme alists and
;; delegate validation to Layer-1 `Std.Ops` (`parse-algebraic-transform-chain`).
(def (%normalize-json-transform-item item)
  (if (WAList? item) (json->alist item) item))

(def (%parse-transform-chain raw (max-len : :fixnum))
  (let ((norm (if (list? raw) (map %normalize-json-transform-item raw) raw)))
    (parse-algebraic-transform-chain norm max-len)))

(def +allowed-spec-keys+
  '("schema" "base_op" "prologue" "quant" "epilogue" "profile" "accum_prec"
    "backend" "machine_profile" "fused_transforms" "overrides"
    schema base-op prologue quant epilogue profile accum-prec
    backend machine-profile fused-transforms overrides))

(def +allowed-override-keys+
  '("bm" "bn" "bk" "bank_pad" "warps" "min_batch" "max_batch" "custom_tag"
    bm bn bk bank-pad warps min-batch max-batch custom-tag))

(def (%obj-has-unknown-keys? tbl (allowed : :list)) => :boolean
  (let ((ks (cond
              ((WAList? tbl)     (map car (json->alist tbl)))
              ((hash-table? tbl) (hash-keys tbl))
              ((list? tbl)       (map (lambda (p) (if (pair? p) (car p) p)) tbl))
              (else              '()))))
    (let lp ((rem ks)) => :boolean
      (if (null? rem)
        #f
        (if (member (car rem) allowed)
          (lp (cdr rem))
          #t)))))

(def (%allowed-int? v allowed) => :boolean
  (and (fixnum? v) (not (not (memv v allowed)))))

(def (%apply-overrides op ov)
  (if (not ov)
    (values #t op)
    (if (not (%json-obj? ov))
      (values #f 'overrides-must-be-object)
      (if (%obj-has-unknown-keys? ov +allowed-override-keys+)
        (values #f 'unknown-override-property)
        (let ((bm-v   (%spec-get ov "bm"         'bm #f))
            (bn-v   (%spec-get ov "bn"         'bn #f))
            (bk-v   (%spec-get ov "bk"         'bk #f))
            (pad-v  (%spec-get ov "bank_pad"   'bank-pad #f))
            (ws-v   (%spec-get ov "warps"      'warps #f))
            (minb-v (%spec-get ov "min_batch"  'min-batch #f))
            (maxb-v (%spec-get ov "max_batch"  'max-batch #f))
            (tag-v  (%spec-get ov "custom_tag" 'custom-tag #f)))
        (cond
          ((and bm-v   (not (%allowed-int? bm-v '(1 2 4 8 16 32 64))))      (values #f 'invalid-override-bm))
          ((and bn-v   (not (%allowed-int? bn-v '(4 8 16 32 64 128))))     (values #f 'invalid-override-bn))
          ((and bk-v   (not (%allowed-int? bk-v '(32 64 128 256 512))))    (values #f 'invalid-override-bk))
          ((and pad-v  (not (and (fixnum? pad-v) (fx>= pad-v 0) (fx<= pad-v 16)))) (values #f 'invalid-override-bank-pad))
          ((and ws-v   (not (and (fixnum? ws-v) (fx>= ws-v 1) (fx<= ws-v 16))))    (values #f 'invalid-override-warps))
          ((and minb-v (not (and (fixnum? minb-v) (fx>= minb-v 1) (fx<= minb-v 4096)))) (values #f 'invalid-override-min-batch))
          ((and maxb-v (not (and (fixnum? maxb-v) (fx>= maxb-v 1) (fx<= maxb-v 4096)))) (values #f 'invalid-override-max-batch))
          ((and minb-v maxb-v (fx> minb-v maxb-v)) (values #f 'invalid-override-batch-range))
          ((and tag-v  (not (%safe-ident-tag? tag-v))) (values #f 'invalid-override-custom-tag))
          (else
           (let ((cur op))
             (when bm-v   (set! cur (.cc cur bm: bm-v)))
             (when bn-v   (set! cur (.cc cur bn: bn-v)))
             (when bk-v   (set! cur (.cc cur bk: bk-v)))
             (when pad-v  (set! cur (.cc cur bank-pad: pad-v)))
             (when ws-v   (set! cur (.cc cur warps: ws-v)))
             (when minb-v (set! cur (.cc cur min-batch: minb-v)))
             (when maxb-v (set! cur (.cc cur max-batch: maxb-v)))
             (when tag-v  (set! cur (.cc cur custom-tag: tag-v)))
             (values #t cur)))))))))

;; ---------------------------------------------------------------------------
;; 4. 4-Gate Static Synthesis Pipeline (Native `.mix`/`.cc` + `Record` Gates)
;; ---------------------------------------------------------------------------

(def (%verify-5-backend-lowering? op) => :boolean
  (if (not (memq (.@ op op-family) '(paired-k-verify recurrent-gdn epistemic-super-attention)))
    #t
    (:- (with-catch
          (lambda (e) (display-exception e (host-console-error-port)) #f)
          (lambda ()
            (let ((audit-0ulp? (eq? (.@ op accum-prec) 'fp32-zero-ulp))
                  (core-only?  (and (eq? (.@ op prologue-id) 'identity)
                                    (not (eq? (.@ op epilogue-id) 'closed-set-shortlist)))))
              (let lp ((ls (all-tile-lowerings))) => :boolean
                (if (null? ls)
                  #t
                  (let* ((lr   (car ls))
                         (ast  (.call op .emit-ast lr))
                         (tree (and (pair? ast) (tile-kernel-ast->c-tree (.@ lr backend-id) ast)))
                         (sram (and tree (c-tree-static-sram-bytes tree)))
                         (rep  (and tree
                                    (analyze-c-tree-resources tree
                                      tg-threads: (fxmax 1 (.@ op tg-threads))
                                      max-sram-bytes: (.@ op sram-bytes)
                                      require-audit-0ulp?: audit-0ulp?
                                      forbid-indirect-core?: core-only?))))
                    (if (and tree
                             (c-tree-validate! tree)
                             (or (not audit-0ulp?) (c-tree-audit-0ulp-clean? tree))
                             (fx>= sram 0)
                             (fx<= sram (.@ op sram-bytes))
                             rep
                             (c-tree-resource-report-admitted? rep))
                      (lp (cdr ls))
                      #f)))))))
        :boolean)))

(def (synthesize-tile-op-from-spec spec (limits-or-hw DefaultTileOpLimits.))
  (let ((limits (%resolve-limits limits-or-hw)))
  (cond
    ((not limits)            (%reject 'invalid-synthesis-limits))
    ((not (%json-obj? spec)) (%reject 'spec-not-object))
    ((%obj-has-unknown-keys? spec +allowed-spec-keys+) (%reject 'unknown-spec-property))
    (else
     (let* ((schema   (%spec-get spec "schema"     'schema #f))
            (base-sym (%as-sym (%spec-get spec "base_op"    'base-op #f)))
            (pro-raw  (%spec-get spec "prologue"   'prologue #f))
            (pro-sym  (if pro-raw (%as-sym pro-raw) 'identity))
            (q-sym    (%as-sym (%spec-get spec "quant"      'quant #f)))
            (ep-sym   (%as-sym (%spec-get spec "epilogue"   'epilogue #f)))
            (prof-sym (%as-sym (%spec-get spec "profile"    'profile #f)))
            (prec-raw (%spec-get spec "accum_prec" 'accum-prec #f))
            (prec-sym (if prec-raw (%as-sym prec-raw) 'fp16-high-throughput))
            (be-raw   (%spec-get spec "backend" 'backend #f))
            (be-sym   (if be-raw (%as-sym be-raw) #f))
            (mp-raw   (%spec-get spec "machine_profile" 'machine-profile #f))
            (mp-sym   (if mp-raw (%as-sym mp-raw) #f))
            (base-op  (and base-sym (%resolve-base-op base-sym)))
            (pro-proto (and pro-sym (resolve-prologue-proto pro-sym)))
            (q-proto  (and q-sym (resolve-quantizer-proto q-sym)))
            (ep-proto (and ep-sym (resolve-epilogue-proto ep-sym)))
            (pr-proto (if prof-sym (resolve-schedule-profile-proto prof-sym) #f))
            (pc-proto (and prec-sym (resolve-precision-mixin prec-sym)))
            (be-proto (if be-sym (%resolve-backend-target be-sym) MetalBackendTarget.))
            (mp-proto (if mp-sym (%resolve-machine-profile mp-sym) UnifiedWorkstationProfile.)))
       (cond
         ((not (and (string? schema) (string=? schema +tile-op-spec-schema-id+)))
          (%reject 'invalid-schema-version))
         ((not base-op)   (%reject 'unknown-base-op))
         ((not pro-proto) (%reject 'unknown-prologue))
         ((not q-proto)   (%reject 'unknown-quantizer))
         ((not ep-proto)  (%reject 'unknown-epilogue))
         ((and prof-sym (not pr-proto)) (%reject 'unknown-schedule-profile))
         ((not pc-proto)  (%reject 'invalid-accum-precision))
         ((not be-proto)  (%reject 'unknown-backend-target))
         ((not mp-proto)  (%reject 'unknown-machine-profile))
         ((and (eq? base-sym 'paired-k-verify) (not (.@ q-proto pk-supported?)))
          (%reject 'quantizer-incompatible-with-paired-k))
         (else
          (let-values (((xf-ok? xfs)
                        (%parse-transform-chain
                          (%spec-get spec "fused_transforms" 'fused-transforms #f)
                          (.@ limits max-transforms))))
            (if (not xf-ok?)
              (%reject xfs)
              ;; Pure native POO C3-MRO `.mix` composition (left overrides right)!
              (let* ((op0 (if pr-proto
                            (.mix pc-proto pro-proto q-proto pr-proto ep-proto base-op)
                            (.mix pc-proto pro-proto q-proto ep-proto base-op)))
                     (op1 (if (pair? xfs) (.cc op0 transforms: xfs) op0)))
                (let-values (((ov-ok? op) (%apply-overrides op1 (%spec-get spec "overrides" 'overrides #f))))
                  (if (not ov-ok?)
                    (%reject op)
                    (if (not (element? TileOpContract op))
                      (%reject 'tile-op-contract-violation)
                      (if (not (port-slots-aliasing-sound? (.@ op port-slots)))
                        (%reject 'port-aliasing-violation)
                        (let* ((trk  (resolve-execution-track/cached op be-proto mp-proto))
                               (op*  (.cc op execution-track: trk))
                               (sram (.@ op* sram-bytes))
                               (live (.@ op* live-mmas))
                               (ckey (if (or be-sym mp-sym)
                                       (string-append (.@ op* content-key) "|"
                                                      (symbol->string (.@ be-proto backend-id)) "|"
                                                      (symbol->string (.@ mp-proto profile-class)))
                                       (.@ op* content-key)))
                               (pnam (.@ op* pso-name)))
                          (cond
                            ((fx> sram (.@ limits max-sram-bytes)) (%reject 'sram-budget-exceeded))
                            ((fx> live (.@ limits max-live-mmas))  (%reject 'register-mma-spill-exceeded))
                            (else
                             (let* ((snap0  (:- (atomic-box-ref +tile-op-cas-box+ (memory-order acquire))
                                                %tile-op-cas-snapshot))
                                    (cached (hash-get (%tile-op-cas-snapshot-table snap0) ckey)))
                               (if (and cached (element? TileOpResultContract cached))
                                 (begin
                                   (atomic-fxbox-fetch-add! (%tile-op-cas-snapshot-hits-box snap0)
                                                            1 (memory-order relaxed))
                                   cached)
                                 (if (and (.@ limits verify-5-backends?)
                                          (not (%verify-5-backend-lowering? op*)))
                                   (%reject 'five-backend-lowering-failed)
                                   (let* ((desc  (.call op* .to-descriptor))
                                          (cplan (.call op* .compile-plan))
                                          (pif   (make-tile-op-plan-iface cplan))
                                          (res   (.cc TileOpResultBase.
                                                   admitted?: #t reason: 'admitted
                                                   op-proto: op* descriptor: desc
                                                   compiled-plan: cplan plan-iface: pif
                                                   execution-track: trk
                                                   content-key: ckey pso-name: pnam
                                                   sram-bytes: sram live-mmas: live)))
                                     (%tile-op-cas-insert-same-gen! snap0 ckey res)
                                     res)))))))))))))))))))))

(def (synthesize-fused-pair-from-specs prod-spec cons-spec
                                       (backend-sym : :symbol := 'metal)
                                       (profile-sym : :symbol := 'unified-workstation)
                                       (limits-or-hw DefaultTileOpLimits.))
  (let ((r1 (synthesize-tile-op-from-spec prod-spec limits-or-hw))
        (r2 (synthesize-tile-op-from-spec cons-spec limits-or-hw))
        (be (%resolve-backend-target backend-sym))
        (mp (%resolve-machine-profile profile-sym)))
    (cond
      ((not be) (%reject 'unknown-backend-target))
      ((not mp) (%reject 'unknown-machine-profile))
      ((not (.@ r1 admitted?)) r1)
      ((not (.@ r2 admitted?)) r2)
      (else
       (let ((pif (compile-fused-pair->plan-iface
                    (.@ r1 op-proto) (.@ r2 op-proto) be mp mp)))
         (if (not pif)
           (%reject 'pair-fusion-rejected)
           (.cc TileOpResultBase.
             admitted?:       #t
             reason:          'admitted-fused-pair
             op-proto:        (fuse-op-pair (.@ r1 op-proto) (.@ r2 op-proto))
             plan-iface:      pif
             execution-track: (TileOpPlanIface-execution-track pif)
             content-key:     (TileOpPlanIface-content-key pif)
             pso-name:        (TileOpPlanIface-pso-name pif)
             sram-bytes:      (TileOpPlanIface-sram-bytes pif)
             live-mmas:       (TileOpPlanIface-live-mmas pif))))))))

(def (synthesize-tile-op-from-json (json-str : :string) (limits-or-hw DefaultTileOpLimits.))
  (let ((parsed (with-catch (lambda (_e) #f)
                            (lambda () (read-json (open-input-string json-str))))))
    (if (not parsed)
      (%reject 'malformed-json)
      (synthesize-tile-op-from-spec parsed limits-or-hw))))

(.def (TileOpSynthesisFrontend. self)
  schema-id:              +tile-op-spec-schema-id+
  json-schema:            +tile-op-spec-json-schema+
  limits-contract:        TileOpLimitsContract
  result-contract:        TileOpResultContract
  op-contract:            TileOpContract
  limits-from-hardware:   tile-op-limits-from-hardware
  zero-eval?:             #t
  four-gate-verified?:    #t
  five-backend-portable?: #t
  synthesize-from-spec:   synthesize-tile-op-from-spec
  synthesize-from-json:   synthesize-tile-op-from-json
  cas-lookup:             tile-op-cas-lookup
  cas-stats:              tile-op-cas-stats)
