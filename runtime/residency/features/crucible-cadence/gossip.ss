;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Homogeneous-Silicon `tile-catalog` FNV-1a-Sealed Federated Capsule Gossip &
;;; Local 5-Backend Shadow-Verification Engine for `serve-ensemble`
;;; (`runtime/residency/features/crucible-cadence/gossip.ss`).
;;;
;;; Enforces Constitutional Law `R2-2` (Zero Cross-Silicon Catalog Pollution):
;;;   - Gate 1: Authenticated peer DID allowlist & self-loopback guard.
;;;   - Gate 2 (`R2-2`): Exact `target-platform-id` & `max-sram-ceiling-bytes` match.
;;;   - Gate 3: Dual 64-bit FNV-1a `capsule-seal` & `bundle-digest` integrity.
;;;   - Gate 4: Anti-replay deduplication & strict Pareto speedup gain.
;;;   - Gate 5: Zero-eval 5-backend `.emit-ast` shadow lowering & contract check.
;;;   - Gate 6: Turn-quiescent stage/commit (`0` tears) + `UserCase > Evolution` writeback.
;;; Strictly ZERO raw mutexes / SpinLocks (`:std/sync/atomic` + CLH FIFO gate), ZERO `Any`, ZERO `eval`.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .cc .call .mix .slot? .has? object?)
        (only-in :clan/poo/type define-type Type. Record Symbol String Bool List element?)
        (only-in :clan/poo/number Real)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops fx-counter-max!)
        :tao3k/kontinuum/std/ops/completion-gate
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        :tao3k/kontinuum/profiles/platforms/objects
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        "./stage.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  +federated-tile-catalog-backends+
  FederatedCapsuleAdmissionOutcomeSymbol
  FederatedTileCatalogCapsuleContract
  FederatedCapsuleAdmissionReceiptContract
  compute-federated-catalog-bundle-digest
  compute-federated-tile-catalog-capsule-seal
  export-federated-tile-catalog-capsule
  federated-tile-catalog-capsule->hash
  federated-tile-catalog-capsule->json
  try-parse-federated-tile-catalog-capsule
  federated-capsule-admission-receipt->hash
  EnsemblePeerCohortDescriptorContract
  audit-federated-op-5-backends
  partition-ensemble-peers-by-silicon-cohort
  route-federated-capsule-to-homogeneous-cohort
  validate-and-admit-federated-tile-catalog-capsule!
  (struct-out federated-tile-catalog-inbox)
  federated-catalog-inbox-enqueue!
  federated-catalog-inbox-drain!
  federated-catalog-inbox-stats
  make-crucible-federated-gossip-stage crucible-cadence-gossip-fault-count reset-crucible-cadence-gossip-fault-count!)
(def *crucible-cadence-gossip-fault-count* (make-atomic-fxbox 0)) (def (crucible-cadence-gossip-fault-count) => :fixnum (atomic-fxbox-ref *crucible-cadence-gossip-fault-count* (memory-order acquire))) (def (reset-crucible-cadence-gossip-fault-count!) => :void (atomic-fxbox-set! *crucible-cadence-gossip-fault-count* 0 (memory-order release)) (void)) (def (%crucible-cadence-gossip-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *crucible-cadence-gossip-fault-count* 1 (memory-order relaxed)) #f)

;; ---------------------------------------------------------------------------
;; 1. Formal Contracts & 5-Backend Verification Domain (ZERO `Any`)
;; ---------------------------------------------------------------------------

(def +federated-tile-catalog-backends+
  '(metal cuda rocm ascend vulkan))

(define-type EnsemblePeerCohortDescriptorContract
  (.cc (Record peer-did:               [String]
               target-platform-id:     [Symbol]
               max-sram-ceiling-bytes: [PositiveInt])
       identity: 'kontinuum.server.scheduler-plane.ensemble-peer-cohort-descriptor))

(def +federated-capsule-outcomes+
  '(committed-quiescent
    staged-for-quiescent-boundary
    heterogeneous-silicon-catalog-rejected
    sram-ceiling-mismatch-rejected
    untrusted-ensemble-peer-did
    self-loopback-capsule-ignored
    federated-capsule-seal-mismatch
    bundle-digest-mismatch
    invalid-calibration-envelope
    local-shadow-synthesis-rejected
    no-pareto-gain-over-local
    duplicate-capsule-replay-ignored))

(define-type (FederatedCapsuleAdmissionOutcomeSymbol @ [Type.])
  .element?: (lambda (x) (and (symbol? x) (not (not (memq x +federated-capsule-outcomes+))))))

(define-type FederatedTileCatalogCapsuleContract
  (.cc (Record sender-did:              [String]
               target-platform-id:      [Symbol]
               max-sram-ceiling-bytes:  [PositiveInt]
               epoch-id:                [PositiveInt]
               pareto-speedup-bps:      [PositiveInt]
               coalesced-narrow-factor: [Real]
               zero-shift-factor:       [Real]
               fp32-epilogue-factor:    [Real]
               dynamic-overlay-json:    [String]
               calibration-digest:      [String]
               promoted-content-keys:   [(List String)]
               promoted-op-specs:       [(List String)]
               bundle-digest:           [String]
               capsule-seal:            [String])
       identity: 'kontinuum.server.scheduler-plane.federated-tile-catalog-capsule))

(define-type FederatedCapsuleAdmissionReceiptContract
  (.cc (Record admitted?:                [Bool]
               outcome:                  [FederatedCapsuleAdmissionOutcomeSymbol]
               sender-did:               [String]
               local-platform-id:        [Symbol]
               peer-platform-id:         [Symbol]
               local-sram-ceiling-bytes: [PositiveInt]
               peer-sram-ceiling-bytes:  [PositiveInt]
               peer-pareto-speedup-bps:  [NonNegativeInt]
               local-baseline-bps:       [NonNegativeInt]
               verified-op-count:        [NonNegativeInt]
               verified-backends-count:  [NonNegativeInt]
               bundle-digest:            [String]
               capsule-seal:             [String]
               active-epoch-id:          [PositiveInt]
               pending-quiescent?:       [Bool]
               evolution-layer-updated?: [Bool]
               weight-reloads:           [NonNegativeInt]
               torn-reads:               [NonNegativeInt])
       identity: 'kontinuum.server.scheduler-plane.federated-capsule-admission-receipt))

;; ---------------------------------------------------------------------------
;; 2. Deterministic 64-Bit FNV-1a Dual Sealing & JSON Serialization
;; ---------------------------------------------------------------------------

(def %fcg-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%fcg-fnv64-hex (s : :string)) => :string
  (let* ((h   (fnv64-u8vector (string->bytes s)))
         (hex (number->string h 16))
         (pad (fxmax 0 (fx- 16 (string-length hex)))))
    (string-append "fnv64:" (make-string pad #\0) hex)))

(def (%fcg-round-4dp (v : :real)) => :flonum
  (/ (round (* (exact->inexact v) 10000.0)) 10000.0))

(def (%fcg-factor-str (v : :real)) => :string
  (number->string (inexact->exact (round (* (exact->inexact v) 10000.0)))))

(def (%fcg-valid-factor? v) => :boolean
  (and (real? v) (finite? v)
       (>= (exact->inexact v) 0.25) (<= (exact->inexact v) 4.0)))

(def (%fcg-nonempty-str-list? xs) => :boolean
  (if (and (list? xs) (pair? xs)
           (let lp ((rs xs))
             (or (null? rs)
                 (and (string? (car rs)) (fx> (string-length (car rs)) 0) (lp (cdr rs))))))
    #t
    #f))

(def (compute-federated-catalog-bundle-digest
       (plat-id : :symbol) (ov-json : :string) (cal-dig : :string) (cks : :list) (specs : :list))
  => :string
  (%fcg-fnv64-hex
    (call-with-output-string
      (lambda (p)
        (display "fed-bundle|" p) (display (symbol->string plat-id) p) (display "|" p)
        (display ov-json p) (display "|" p) (display cal-dig p) (display "|" p)
        (for-each (lambda (k) (display k p) (display "," p)) cks) (display "|" p)
        (for-each (lambda (s) (display s p) (display ";" p)) specs)))))

(def (compute-federated-tile-catalog-capsule-seal
       (sender-did : :string) (plat-id : :symbol) (sram-b : :fixnum)
       (epoch-id : :fixnum) (speedup-bps : :fixnum)
       (cn-fac : :real) (zs-fac : :real) (fp-fac : :real)
       (ov-json : :string) (cal-dig : :string) (b-dig : :string)
       (cks : :list) (specs : :list))
  => :string
  (%fcg-fnv64-hex
    (call-with-output-string
      (lambda (p)
        (display "dsl/federated-tile-catalog-capsule|" p)
        (display sender-did p) (display "|" p)
        (display (symbol->string plat-id) p) (display "|" p)
        (display (number->string sram-b) p) (display "|" p)
        (display (number->string epoch-id) p) (display "|" p)
        (display (number->string speedup-bps) p) (display "|" p)
        (display (%fcg-factor-str cn-fac) p) (display ":" p)
        (display (%fcg-factor-str zs-fac) p) (display ":" p)
        (display (%fcg-factor-str fp-fac) p) (display "|" p)
        (display ov-json p) (display "|" p)
        (display cal-dig p) (display "|" p) (display b-dig p) (display "|" p)
        (for-each (lambda (k) (display k p) (display "," p)) cks) (display "|" p)
        (for-each (lambda (s) (display s p) (display ";" p)) specs)))))

(def (%extract-overlay-factors (ov-json : :string) fallback-cal)
  (let* ((ht     (with-catch %crucible-cadence-gossip-record-fault-false! (lambda () (string->json ov-json %fcg-json-opts))))
         (ops-ht (and (hash-table? ht) (hash-get ht "ops")))
         (cn0    (if (tile-solver-calibration? fallback-cal)
                   (tile-solver-calibration-coalesced-narrow-factor fallback-cal) 1.0))
         (zs0    (if (tile-solver-calibration? fallback-cal)
                   (tile-solver-calibration-zero-shift-factor fallback-cal) 1.0))
         (fp0    (if (tile-solver-calibration? fallback-cal)
                   (tile-solver-calibration-fp32-epilogue-factor fallback-cal) 1.0))
         (cn     (or (and (hash-table? ops-ht) (hash-get ops-ht "coalesced-narrow-factor")) cn0))
         (zs     (or (and (hash-table? ops-ht) (hash-get ops-ht "zero-shift-factor")) zs0))
         (fp     (or (and (hash-table? ops-ht) (hash-get ops-ht "fp32-epilogue-factor")) fp0)))
    (values (%fcg-round-4dp cn) (%fcg-round-4dp zs) (%fcg-round-4dp fp))))

(def (%build-sealed-capsule sender-did plat-id sram-b ep-id speedup-bps cn zs fp ov-json cal-dig cks specs)
  (let* ((s-did sender-did)
         (b-dig (compute-federated-catalog-bundle-digest plat-id ov-json cal-dig cks specs))
         (seal  (compute-federated-tile-catalog-capsule-seal
                  s-did plat-id sram-b ep-id speedup-bps
                  cn zs fp ov-json cal-dig b-dig cks specs)))
    (.o sender-did: s-did target-platform-id: plat-id
        max-sram-ceiling-bytes: sram-b epoch-id: ep-id
        pareto-speedup-bps: speedup-bps
        coalesced-narrow-factor: cn zero-shift-factor: zs fp32-epilogue-factor: fp
        dynamic-overlay-json: ov-json calibration-digest: cal-dig
        promoted-content-keys: cks promoted-op-specs: specs
        bundle-digest: b-dig capsule-seal: seal)))

(def (export-federated-tile-catalog-capsule
       source
       sender-did:         (sender-did "did:kontinuum:local-peer")
       pareto-speedup-bps: (speedup-bps 11500)
       epoch-id:           (epoch-override #f)
       sram-ceiling-bytes: (sram-override #f))
  (cond
    ((element? PersistedCatalogBundleContract source)
     (let* ((plat-id (.@ source platform-id))
            (mach    (load-machine-profile plat-id))
            (sram-b  (or sram-override (.@ (.@ mach hardware) core-sram-bytes)))
            (ep-id   (or epoch-override (fxmax 1 (.@ source epoch-count))))
            (ov-json (.@ source dynamic-overlay-json))
            (cal-dig (.@ source calibration-digest))
            (cks     (.@ source promoted-content-keys))
            (specs   (.@ source promoted-op-specs)))
       (let-values (((cn zs fp) (%extract-overlay-factors ov-json (.@ (.@ mach ops) calibration))))
         (%build-sealed-capsule sender-did plat-id sram-b ep-id speedup-bps
                                cn zs fp ov-json cal-dig cks specs))))
    ((element? PlatformAdaptationReceiptContract source)
     (let* ((mach    (.@ source adapted-machine))
            (plat-id (.@ source platform-id))
            (sram-b  (or sram-override (.@ (.@ mach hardware) core-sram-bytes)))
            (ep-id   (or epoch-override 1))
            (ov-json (.@ source dynamic-overlay-json))
            (cal     (.@ (.@ mach ops) calibration))
            (cn      (%fcg-round-4dp (tile-solver-calibration-coalesced-narrow-factor cal)))
            (zs      (%fcg-round-4dp (tile-solver-calibration-zero-shift-factor cal)))
            (fp      (%fcg-round-4dp (tile-solver-calibration-fp32-epilogue-factor cal)))
            (cal-dig (%fcg-fnv64-hex ov-json))
            (cks     (map (lambda (e) (.@ e content-key)) (.@ (.@ source crystallized-module) entries)))
            (specs   (.@ source promoted-op-specs))
            (eff-cks (if (fx= (length cks) (length specs)) cks (map %fcg-fnv64-hex specs))))
       (%build-sealed-capsule sender-did plat-id sram-b ep-id speedup-bps
                              cn zs fp ov-json cal-dig eff-cks specs)))
    (else
     (error "export-federated-tile-catalog-capsule: expected PersistedCatalogBundleContract or PlatformAdaptationReceiptContract"
            source))))

(def (federated-tile-catalog-capsule->hash cap)
  (hash ("schema"                  "dsl/federated-tile-catalog-capsule")
        ("sender_did"              (.@ cap sender-did))
        ("target_platform_id"      (symbol->string (.@ cap target-platform-id)))
        ("max_sram_ceiling_bytes"  (.@ cap max-sram-ceiling-bytes))
        ("epoch_id"                (.@ cap epoch-id))
        ("pareto_speedup_bps"      (.@ cap pareto-speedup-bps))
        ("coalesced_narrow_factor" (.@ cap coalesced-narrow-factor))
        ("zero_shift_factor"       (.@ cap zero-shift-factor))
        ("fp32_epilogue_factor"    (.@ cap fp32-epilogue-factor))
        ("dynamic_overlay_json"    (.@ cap dynamic-overlay-json))
        ("calibration_digest"      (.@ cap calibration-digest))
        ("promoted_content_keys"   (.@ cap promoted-content-keys))
        ("promoted_op_specs"       (.@ cap promoted-op-specs))
        ("bundle_digest"           (.@ cap bundle-digest))
        ("capsule_seal"            (.@ cap capsule-seal))))

(def (federated-tile-catalog-capsule->json cap) => :string
  (:- (json->string (federated-tile-catalog-capsule->hash cap)) :string))

(def (try-parse-federated-tile-catalog-capsule raw)
  (if (and (object? raw) (element? FederatedTileCatalogCapsuleContract raw))
    (values #t raw)
    (let ((ht (cond ((hash-table? raw) raw)
                    ((string? raw)
                     (with-catch %crucible-cadence-gossip-record-fault-false! (lambda () (string->json raw %fcg-json-opts))))
                    (else #f))))
      (if (not (and (hash-table? ht)
                    (equal? (hash-get ht "schema") "dsl/federated-tile-catalog-capsule")))
        (values #f 'invalid-federated-capsule-schema)
        (let ((sdid  (hash-get ht "sender_did"))
              (pstr  (hash-get ht "target_platform_id"))
              (sram  (hash-get ht "max_sram_ceiling_bytes"))
              (ep    (hash-get ht "epoch_id"))
              (sbps  (hash-get ht "pareto_speedup_bps"))
              (cn    (hash-get ht "coalesced_narrow_factor"))
              (zs    (hash-get ht "zero_shift_factor"))
              (fp    (hash-get ht "fp32_epilogue_factor"))
              (ov    (hash-get ht "dynamic_overlay_json"))
              (cdig  (hash-get ht "calibration_digest"))
              (cks   (hash-get ht "promoted_content_keys"))
              (specs (hash-get ht "promoted_op_specs"))
              (bdig  (hash-get ht "bundle_digest"))
              (seal  (hash-get ht "capsule_seal")))
          (if (not (and (string? sdid) (fx> (string-length sdid) 0)
                        (string? pstr) (fx> (string-length pstr) 0)
                        (fixnum? sram) (fx> sram 0) (fixnum? ep) (fx> ep 0)
                        (fixnum? sbps) (fx> sbps 0)
                        (real? cn) (real? zs) (real? fp)
                        (string? ov) (string? cdig)
                        (%fcg-nonempty-str-list? cks) (%fcg-nonempty-str-list? specs)
                        (fx= (length cks) (length specs))
                        (string? bdig) (string? seal)))
            (values #f 'malformed-federated-capsule-fields)
            (values #t
                    (.o sender-did: sdid target-platform-id: (string->symbol pstr)
                        max-sram-ceiling-bytes: sram epoch-id: ep
                        pareto-speedup-bps: sbps
                        coalesced-narrow-factor: (%fcg-round-4dp cn)
                        zero-shift-factor: (%fcg-round-4dp zs)
                        fp32-epilogue-factor: (%fcg-round-4dp fp)
                        dynamic-overlay-json: ov calibration-digest: cdig
                        promoted-content-keys: cks promoted-op-specs: specs
                        bundle-digest: bdig capsule-seal: seal))))))))

;; ---------------------------------------------------------------------------
;; 3. Fail-Closed 6-Gate Homogeneous-Silicon Admission & 5-Backend Shadow Eval
;; ---------------------------------------------------------------------------

(def (%audit-op-on-lowering? op lr (local-sram-b : :fixnum)) => :boolean
  (if (not (memq (.@ op op-family) '(paired-k-verify recurrent-gdn epistemic-super-attention)))
    (fx<= (.@ op sram-bytes) local-sram-b)
    (with-catch
      (lambda (e) (display-exception e (host-console-error-port)) #f)
      (lambda ()
        (let* ((bid         (.@ lr backend-id))
               (audit-0ulp? (eq? (.@ op accum-prec) 'fp32-zero-ulp))
               (core-only?  (and (eq? (.@ op prologue-id) 'identity)
                                 (not (eq? (.@ op epilogue-id) 'closed-set-shortlist))))
               (ast         (.call op .emit-ast lr))
               (tree        (and (pair? ast) (tile-kernel-ast->c-tree bid ast)))
               (sram        (and tree (c-tree-static-sram-bytes tree)))
               (rep         (and tree
                                 (analyze-c-tree-resources tree
                                   tg-threads: (fxmax 1 (.@ op tg-threads))
                                   max-sram-bytes: local-sram-b
                                   require-audit-0ulp?: audit-0ulp?
                                   forbid-indirect-core?: core-only?))))
          (not (not (and tree
                         (c-tree-validate! tree)
                         (or (not audit-0ulp?) (c-tree-audit-0ulp-clean? tree))
                         (or (not (string=? bid "ascend"))
                             (c-tree-audit-npu-hygiene-clean? tree))
                         (fx>= sram 0)
                         (fx<= sram local-sram-b)
                         rep
                         (c-tree-resource-report-admitted? rep)))))))))

(def (audit-federated-op-5-backends
       (specs : :list) hw (local-sram-b : :fixnum)
       lowerings: (lowerings (all-tile-lowerings)))
  (if (or (null? specs) (null? lowerings))
    (hash ("admitted" #f) ("verified_op_count" 0) ("verified_backends" '())
          ("failed_backend" "empty-specs-or-lowerings"))
    (let lp-op ((rem specs) (op-cnt 0))
      (if (null? rem)
        (hash ("admitted"          #t)
              ("verified_op_count" op-cnt)
              ("verified_backends" (map (lambda (lr) (.@ lr backend-id)) lowerings))
              ("failed_backend"    ""))
        (let ((res (with-catch %crucible-cadence-gossip-record-fault-false!
                               (lambda () (synthesize-tile-op-from-json (car rem) hw)))))
          (if (not (and res (.@ res admitted?)))
            (hash ("admitted" #f) ("verified_op_count" op-cnt)
                  ("verified_backends" '()) ("failed_backend" "frontend-synthesis"))
            (let ((op (.@ res op-proto)))
              (if (fx> (.@ op sram-bytes) local-sram-b)
                (hash ("admitted" #f) ("verified_op_count" op-cnt)
                      ("verified_backends" '()) ("failed_backend" "sram-ceiling"))
                (let lp-lr ((ls lowerings) (acc-b '()))
                  (if (null? ls)
                    (lp-op (cdr rem) (fx+ op-cnt 1))
                    (let* ((lr  (car ls))
                           (bid (if (and (object? lr) (.has? lr backend-id)) (.@ lr backend-id) "unknown")))
                      (if (%audit-op-on-lowering? op lr local-sram-b)
                        (lp-lr (cdr ls) (append acc-b (list bid)))
                        (hash ("admitted"          #f)
                              ("verified_op_count" op-cnt)
                              ("verified_backends" acc-b)
                              ("failed_backend"    bid))))))))))))))

(def (%verify-5-backend-shadow-specs? (specs : :list) hw (local-sram-b : :fixnum))
  => :boolean
  (not (not (hash-get (audit-federated-op-5-backends specs hw local-sram-b) "admitted"))))

(def (%verify-npu-capsule-shadow-firewall?
       (local-plat : :symbol) (local-sram : :fixnum) local-hw (ov-json : :string))
  => :boolean
  (let* ((dc      (and (object? local-hw) (.slot? local-hw 'device-class)
                       (.@ local-hw device-class)))
         (is-npu? (or (eq? dc 'npu) (and (string? dc) (string=? dc "npu"))))
         (ov-ht   (with-catch %crucible-cadence-gossip-record-fault-false!
                              (lambda () (string->json ov-json %fcg-json-opts))))
         (npu-sch (and (hash-table? ov-ht) (hash-get ov-ht "npu_pipe_schedule")))
         (npu-ab  (and (hash-table? ov-ht) (hash-get ov-ht "npu_abba_trace"))))
    (if (not (or is-npu? npu-sch npu-ab))
      #t
      (let* ((cand (if (hash-table? npu-sch)
                     npu-sch
                     (hash ("target_platform_id"      (symbol->string local-plat))
                           ("max_sram_ceiling_bytes"  local-sram))))
             (rcpt (with-catch
                     %crucible-cadence-gossip-record-fault-false!
                     (lambda ()
                       (.call STileLang. .admit-npu-shadow-candidate
                              cand
                              local-platform-id:        local-plat
                              local-sram-ceiling-bytes: local-sram
                              abba-spec:                npu-ab)))))
        (and (object? rcpt) (eq? (.@ rcpt admitted?) #t))))))

(def (partition-ensemble-peers-by-silicon-cohort (peer-descriptors : :list))
  (let ((cohorts (make-hash-table)))
    (for-each
      (lambda (desc)
        (when (and (object? desc) (element? EnsemblePeerCohortDescriptorContract desc))
          (let* ((key (string-append (symbol->string (.@ desc target-platform-id))
                                     ":"
                                     (number->string (.@ desc max-sram-ceiling-bytes))))
                 (cur (or (hash-get cohorts key) '()))
                 (did (.@ desc peer-did)))
            (unless (member did cur)
              (hash-put! cohorts key (append cur (list did)))))))
      peer-descriptors)
    cohorts))

(def (route-federated-capsule-to-homogeneous-cohort raw-capsule (peer-descriptors : :list))
  => :list
  (let-values (((ok? cap) (try-parse-federated-tile-catalog-capsule raw-capsule)))
    (if (not ok?)
      '()
      (let* ((cohorts (partition-ensemble-peers-by-silicon-cohort peer-descriptors))
             (key     (string-append (symbol->string (.@ cap target-platform-id))
                                     ":"
                                     (number->string (.@ cap max-sram-ceiling-bytes))))
             (dids    (or (hash-get cohorts key) '()))
             (sdid    (.@ cap sender-did)))
        (let lp ((xs dids) (acc '()))
          (cond ((null? xs) (reverse acc))
                ((string=? (car xs) sdid) (lp (cdr xs) acc))
                (else (lp (cdr xs) (cons (car xs) acc)))))))))

(def (%make-reject-receipt
       (outcome : :symbol) (sender-did : :string)
       (local-plat : :symbol) (peer-plat : :symbol)
       (local-sram : :fixnum) (peer-sram : :fixnum)
       (peer-bps : :fixnum) (local-bps : :fixnum)
       (b-dig : :string) (seal : :string)
       (coord : quiescent-catalog-coordinator))
  (let ((tel  (quiescent-coord-telemetry coord))
        (outc outcome)
        (s-did sender-did))
    (.o admitted?: #f outcome: outc sender-did: s-did
        local-platform-id: local-plat peer-platform-id: peer-plat
        local-sram-ceiling-bytes: local-sram peer-sram-ceiling-bytes: peer-sram
        peer-pareto-speedup-bps: peer-bps local-baseline-bps: local-bps
        verified-op-count: 0 verified-backends-count: 0
        bundle-digest: b-dig capsule-seal: seal
        active-epoch-id: (.@ tel active-epoch-id)
        pending-quiescent?: (.@ tel has-pending?)
        evolution-layer-updated?: #f
        weight-reloads: (.@ tel weight-reloads)
        torn-reads: (.@ tel torn-reads))))

(def (validate-and-admit-federated-tile-catalog-capsule!
       raw-capsule
       coordinator:        (coord-opt #f)
       dynamic-config-rt:  (dyn-cfg-rt #f)
       local-did:          (local-did "")
       trusted-peer-dids:  (trusted-peers '())
       local-baseline-bps: (local-bps 10000)
       seen-seals-table:   (seen-tbl #f)
       host-jitter-pct:    (jitter-pct 0))
  (let* ((coord      (if (quiescent-catalog-coordinator? coord-opt)
                       coord-opt
                       (current-server-quiescent-crucible-coordinator)))
         (local-mach (quiescent-coord-active-machine coord))
         (local-hw   (.@ local-mach hardware))
         (t-proto    (and dyn-cfg-rt
                          (memq 'tile-catalog (dynamic-config-domain-ids dyn-cfg-rt))
                          (dynamic-config-active-proto dyn-cfg-rt 'tile-catalog)))
         (local-plat (if (and (object? t-proto) (.slot? t-proto 'target-platform-id))
                       (.@ t-proto target-platform-id)
                       (.@ local-mach platform-id)))
         (local-sram (if (and (object? t-proto) (.slot? t-proto 'max-sram-ceiling-bytes))
                       (.@ t-proto max-sram-ceiling-bytes)
                       (.@ local-hw core-sram-bytes))))
    (let-values (((p-ok? cap) (try-parse-federated-tile-catalog-capsule raw-capsule)))
      (if (not p-ok?)
        (%make-reject-receipt 'federated-capsule-seal-mismatch "unknown"
                              local-plat local-plat local-sram local-sram 0 local-bps "" "" coord)
        (let* ((sdid      (.@ cap sender-did))
               (peer-plat (.@ cap target-platform-id))
               (peer-sram (.@ cap max-sram-ceiling-bytes))
               (ep-id     (.@ cap epoch-id))
               (peer-bps  (.@ cap pareto-speedup-bps))
               (cn        (.@ cap coalesced-narrow-factor))
               (zs        (.@ cap zero-shift-factor))
               (fp        (.@ cap fp32-epilogue-factor))
               (ov-json   (.@ cap dynamic-overlay-json))
               (cal-dig   (.@ cap calibration-digest))
               (cks       (.@ cap promoted-content-keys))
               (specs     (.@ cap promoted-op-specs))
               (b-dig     (.@ cap bundle-digest))
               (seal      (.@ cap capsule-seal))
               (exp-bdig  (compute-federated-catalog-bundle-digest peer-plat ov-json cal-dig cks specs))
               (exp-seal  (compute-federated-tile-catalog-capsule-seal
                            sdid peer-plat peer-sram ep-id peer-bps
                            cn zs fp ov-json cal-dig b-dig cks specs))
               (rej       (lambda (outc)
                            (%make-reject-receipt outc sdid local-plat peer-plat
                                                  local-sram peer-sram peer-bps local-bps
                                                  b-dig seal coord))))
          (cond
            ((and (fx> (string-length local-did) 0) (string=? sdid local-did))
             (rej 'self-loopback-capsule-ignored))
            ((and (pair? trusted-peers) (not (member sdid trusted-peers)))
             (rej 'untrusted-ensemble-peer-did))
            ((or (not (eq? peer-plat local-plat)) (not (eq? peer-plat (.@ local-mach platform-id))))
             (rej 'heterogeneous-silicon-catalog-rejected))
            ((or (not (fx= peer-sram local-sram)) (not (fx= peer-sram (.@ local-hw core-sram-bytes))))
             (rej 'sram-ceiling-mismatch-rejected))
            ((not (string=? seal exp-seal))
             (rej 'federated-capsule-seal-mismatch))
            ((not (string=? b-dig exp-bdig))
             (rej 'bundle-digest-mismatch))
            ((and (hash-table? seen-tbl) (hash-key? seen-tbl seal))
             (rej 'duplicate-capsule-replay-ignored))
            ((fx<= peer-bps local-bps)
             (rej 'no-pareto-gain-over-local))
            ((not (and (%fcg-valid-factor? cn) (%fcg-valid-factor? zs) (%fcg-valid-factor? fp)))
             (rej 'invalid-calibration-envelope))
            ((not (%verify-5-backend-shadow-specs? specs local-hw local-sram))
             (rej 'local-shadow-synthesis-rejected))
            ((not (%verify-npu-capsule-shadow-firewall? local-plat local-sram local-hw ov-json))
             (rej 'local-shadow-synthesis-rejected))
            (else
             (let-values (((m-ok? adapted-mach)
                           (try-load-machine-profile
                             local-mach dynamic-overlay: ov-json ai-op-specs: specs)))
               (if (not m-ok?)
                 (rej 'local-shadow-synthesis-rejected)
                 (let* ((swp  (quiescent-coord-stage-or-commit!
                                coord adapted-mach
                                artifact-digest:   (string-append "federated-capsule:" b-dig)
                                promoted-op-count: (length specs)
                                verified?: #t pareto-gain?: #t host-jitter-pct: jitter-pct))
                        (adm? (.@ swp admitted?))
                        (evo-ok?
                          (and adm? (object? t-proto)
                               (with-catch
                                 %crucible-cadence-gossip-record-fault-false!
                                 (lambda ()
                                   (let-values (((ok? _g _i)
                                                 (dynamic-config-reload-evolution-json!
                                                   dyn-cfg-rt 'tile-catalog
                                                   (json->string
                                                     (hash ("coalesced-narrow-factor" cn)
                                                           ("zero-shift-factor"       zs)
                                                           ("fp32-epilogue-factor"    fp))))))
                                     ok?)))))
                        (_m   (when (and adm? (hash-table? seen-tbl)) (hash-put! seen-tbl seal #t)))
                        (tel  (quiescent-coord-telemetry coord))
                        (outc (if adm?
                                (if (eq? (.@ swp outcome) 'staged-for-quiescent-boundary)
                                  'staged-for-quiescent-boundary
                                  'committed-quiescent)
                                'local-shadow-synthesis-rejected)))
                   (.o admitted?:                adm?
                       outcome:                  outc
                       sender-did:               sdid
                       local-platform-id:        local-plat
                       peer-platform-id:         peer-plat
                       local-sram-ceiling-bytes: local-sram
                       peer-sram-ceiling-bytes:  peer-sram
                       peer-pareto-speedup-bps:  peer-bps
                       local-baseline-bps:       local-bps
                       verified-op-count:        (if adm? (length specs) 0)
                       verified-backends-count:  (if adm? (length +federated-tile-catalog-backends+) 0)
                       bundle-digest:            b-dig
                       capsule-seal:             seal
                       active-epoch-id:          (.@ tel active-epoch-id)
                       pending-quiescent?:       (.@ swp pending?)
                       evolution-layer-updated?: (not (not evo-ok?))
                       weight-reloads:           (.@ tel weight-reloads)
                       torn-reads:               (.@ tel torn-reads))))))))))))

(def (federated-capsule-admission-receipt->hash r)
  (hash ("admitted"                 (.@ r admitted?))
        ("outcome"                  (symbol->string (.@ r outcome)))
        ("sender_did"               (.@ r sender-did))
        ("local_platform_id"        (symbol->string (.@ r local-platform-id)))
        ("peer_platform_id"         (symbol->string (.@ r peer-platform-id)))
        ("local_sram_ceiling_bytes" (.@ r local-sram-ceiling-bytes))
        ("peer_sram_ceiling_bytes"  (.@ r peer-sram-ceiling-bytes))
        ("peer_pareto_speedup_bps"  (.@ r peer-pareto-speedup-bps))
        ("local_baseline_bps"       (.@ r local-baseline-bps))
        ("verified_op_count"        (.@ r verified-op-count))
        ("verified_backends_count"  (.@ r verified-backends-count))
        ("bundle_digest"            (.@ r bundle-digest))
        ("capsule_seal"             (.@ r capsule-seal))
        ("active_epoch_id"          (.@ r active-epoch-id))
        ("pending_quiescent"        (.@ r pending-quiescent?))
        ("evolution_layer_updated"  (.@ r evolution-layer-updated?))
        ("weight_reloads"           (.@ r weight-reloads))
        ("torn_reads"               (.@ r torn-reads))))

;; ---------------------------------------------------------------------------
;; 4. Bounded Lock-Free CAS Federated Capsule Inbox & `CadenceStageProto.` Stage
;; ---------------------------------------------------------------------------

(defstruct federated-tile-catalog-inbox
  ((local-did  : :string)
   (max-queue  : :fixnum)
   (queue-box  : :object)
   (enqueued-b : :object)
   (dropped-b  : :object)
   (drained-b  : :object))
  final: #t
  constructor: :init!)

(defmethod {:init! federated-tile-catalog-inbox}
  (lambda (self
           (local-did : :string := "did:kontinuum:local")
           (max-queue : :fixnum := 16))
    (struct-instance-init!
      self
      local-did (fxmax 1 max-queue) (make-atomic-box '())
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (federated-catalog-inbox-enqueue! (inbox : federated-tile-catalog-inbox) raw-capsule)
  => :boolean
  (using (ib inbox :- federated-tile-catalog-inbox)
    (let ((qbox ib.queue-box)
          (cap  ib.max-queue))
      (let lp ()
        (let ((cur (:- (atomic-box-ref qbox (memory-order acquire)) :list)))
          (if (fx>= (length cur) cap)
            (begin
              (atomic-fxbox-fetch-add! ib.dropped-b 1 (memory-order relaxed))
              #f)
            (let ((nxt (append cur (list raw-capsule))))
              (if (eq? (atomic-box-compare-and-swap! qbox cur nxt (memory-order acquire-release)) cur)
                (begin
                  (atomic-fxbox-fetch-add! ib.enqueued-b 1 (memory-order relaxed))
                  #t)
                (lp)))))))))

(def (federated-catalog-inbox-drain! (inbox : federated-tile-catalog-inbox)) => :list
  (using (ib inbox :- federated-tile-catalog-inbox)
    (let ((items (:- (atomic-box-swap! ib.queue-box '() (memory-order acquire-release)) :list)))
      (when (pair? items)
        (atomic-fxbox-fetch-add! ib.drained-b (length items) (memory-order relaxed)))
      items)))

(def (federated-catalog-inbox-stats (inbox : federated-tile-catalog-inbox))
  (using (ib inbox :- federated-tile-catalog-inbox)
    (hash ("local_did"      ib.local-did)
          ("max_queue"      ib.max-queue)
          ("queued"         (length (:- (atomic-box-ref ib.queue-box (memory-order acquire)) :list)))
          ("enqueued_total" (atomic-fxbox-ref ib.enqueued-b (memory-order acquire)))
          ("dropped_total"  (atomic-fxbox-ref ib.dropped-b (memory-order acquire)))
          ("drained_total"  (atomic-fxbox-ref ib.drained-b (memory-order acquire))))))

(def (make-crucible-federated-gossip-stage
       (inbox-arg : federated-tile-catalog-inbox)
       coordinator:         (coord-opt #f)
       dynamic-config-rt:   (dyn-cfg-rt #f)
       trusted-peer-dids:   (trusted-peers '())
       initial-speedup-bps: (init-bps 10000)
       cadence-events:      (cadence-events 2)
       broadcast-fn:        (broadcast-fn #f)
       stage-name:          (stage-name 'crucible-federated-catalog-gossip))
  (let ((coord        (if (quiescent-catalog-coordinator? coord-opt)
                        coord-opt
                        (current-server-quiescent-crucible-coordinator)))
        (lock         (make-completion-fifo-gate))
        (seen-seals   (make-hash-table))
        (best-bps-b   (make-atomic-fxbox (fxmax 10000 init-bps)))
        (admitted-b   (make-atomic-fxbox 0))
        (rejected-b   (make-atomic-fxbox 0))
        (het-rej-b    (make-atomic-fxbox 0))
        (seal-rej-b   (make-atomic-fxbox 0))
        (peer-rej-b   (make-atomic-fxbox 0))
        (published-b  (make-atomic-fxbox 0))
        (last-outcome 'idle)
        (last-seal    ""))
    (.mix
      (.o name: stage-name trigger-every: (fxmax 1 cadence-events)
          inbox: inbox-arg coordinator: coord
          .publish-local-bundle!:
            (lambda (bundle-or-adapt (speedup-bps 11800))
              (let* ((ep-id (.@ (quiescent-coord-active-snapshot coord) epoch-id))
                     (cap   (export-federated-tile-catalog-capsule
                              bundle-or-adapt
                              sender-did:         (federated-tile-catalog-inbox-local-did inbox-arg)
                              pareto-speedup-bps: speedup-bps epoch-id: ep-id)))
                (call-with-completion-fifo-gate lock (lambda () (hash-put! seen-seals (.@ cap capsule-seal) #t)))
                (fx-counter-max! best-bps-b speedup-bps)
                (when (procedure? broadcast-fn) (broadcast-fn cap))
                (atomic-fxbox-fetch-add! published-b 1 (memory-order relaxed))
                cap))
          .on-fire!:
            (lambda (_ctx)
              (let ((items (federated-catalog-inbox-drain! inbox-arg)))
                (if (null? items)
                  (call-with-completion-fifo-gate lock (lambda () last-outcome))
                  (let lp ((xs items) (final-out 'idle))
                    (if (null? xs)
                      final-out
                      (let* ((cur-bps (atomic-fxbox-ref best-bps-b (memory-order acquire)))
                             (rcpt    (call-with-completion-fifo-gate lock
                                        (lambda ()
                                          (validate-and-admit-federated-tile-catalog-capsule!
                                            (car xs) coordinator: coord dynamic-config-rt: dyn-cfg-rt
                                            local-did: (federated-tile-catalog-inbox-local-did inbox-arg)
                                            trusted-peer-dids: trusted-peers
                                            local-baseline-bps: cur-bps seen-seals-table: seen-seals))))
                             (outc    (.@ rcpt outcome)))
                        (if (.@ rcpt admitted?)
                          (begin
                            (atomic-fxbox-fetch-add! admitted-b 1 (memory-order relaxed))
                            (fx-counter-max! best-bps-b (.@ rcpt peer-pareto-speedup-bps)))
                          (begin
                            (atomic-fxbox-fetch-add! rejected-b 1 (memory-order relaxed))
                            (case outc
                              ((heterogeneous-silicon-catalog-rejected sram-ceiling-mismatch-rejected)
                               (atomic-fxbox-fetch-add! het-rej-b 1 (memory-order relaxed)))
                              ((federated-capsule-seal-mismatch bundle-digest-mismatch)
                               (atomic-fxbox-fetch-add! seal-rej-b 1 (memory-order relaxed)))
                              ((untrusted-ensemble-peer-did)
                               (atomic-fxbox-fetch-add! peer-rej-b 1 (memory-order relaxed))))))
                        (call-with-completion-fifo-gate lock (lambda () (set! last-outcome outc) (set! last-seal (.@ rcpt capsule-seal))))
                        (lp (cdr xs) outc)))))))
          .snapshot:
            (lambda ()
              (let ((tel (quiescent-coord-telemetry coord)))
                (call-with-completion-fifo-gate lock
                  (lambda ()
                    (hash ("stage"                        (symbol->string stage-name))
                          ("local_baseline_speedup_bps"   (atomic-fxbox-ref best-bps-b (memory-order acquire)))
                          ("capsules_admitted"            (atomic-fxbox-ref admitted-b (memory-order acquire)))
                          ("capsules_rejected"            (atomic-fxbox-ref rejected-b (memory-order acquire)))
                          ("heterogeneous_silicon_blocks" (atomic-fxbox-ref het-rej-b (memory-order acquire)))
                          ("tampered_seal_blocks"         (atomic-fxbox-ref seal-rej-b (memory-order acquire)))
                          ("untrusted_peer_blocks"        (atomic-fxbox-ref peer-rej-b (memory-order acquire)))
                          ("capsules_published"           (atomic-fxbox-ref published-b (memory-order acquire)))
                          ("last_outcome"                 (symbol->string last-outcome))
                          ("last_capsule_seal"            last-seal)
                          ("inbox"                        (federated-catalog-inbox-stats inbox-arg))
                          ("active_epoch_id"              (.@ tel active-epoch-id))
                          ("weight_reloads"               (.@ tel weight-reloads))
                          ("torn_reads"                   (.@ tel torn-reads)))))))
          .shutdown!: (lambda () (void)))
      CadenceStageProto.)))
