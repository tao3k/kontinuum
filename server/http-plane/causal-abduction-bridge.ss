;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   CausalAbductionBridge
;;;
;;; Long-Thinking Causal Abduction Serving Bridge Helper
;;; (`server/http-plane/causal-abduction-bridge.ss`):
;;;   - Pure-Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Provides:
;;;       1. High-Authority Telemetry Short-Circuit (`causal-ir-telemetry-slots-grounded?`)
;;;          — skips Metal Lifter (`0 ms`, `0 GPU`) when rank-2/3 telemetry already covers
;;;          all required incident slots.
;;;       2. JSON parser for Dusa FiniteChoice `belief_worlds`.
;;;       3. KV-Coherent Metal `MODE=ABDUCT` Counterfactual Ping-Pong Oracle
;;;          (`causal-run-metal-abduction-ping-pong!`) feeding ONLY the Minimal Unsat Core
;;;          to `OpenJEV-4B` and gating every synthesized action through Tier-0 (`Lean 4 Thm 16`).

(import :std/format
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/types
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/objects
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/features/causal-operator/types
        :tao3k/kontinuum/server/http-plane/features/causal-operator/objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  causal-ir-compat-incident-schema
  causal-ir-telemetry-slots-grounded?
  causal-ir-parse-belief-worlds
  causal-ir-parse-abduced-line
  causal-run-metal-abduction-ping-pong!
  causal-ir-attach-lt2-meta!
  causal-ir-attach-quality-certification!
  causal-ir-evict-tenant-lineage!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def (%sym x (fb 'unknown))
  (cond ((symbol? x) x)
        ((and (string? x) (fx> (string-length x) 0)) (string->symbol x))
        (else fb)))

(def (%kleene x)
  (cond ((eq? x #t) 'true)
        ((eq? x #f) 'false)
        ((symbol? x) x)
        ((string? x)
         (cond ((string=? x "true") 'true)
               ((string=? x "false") 'false)
               ((string=? x "unknown") 'unknown)
               (else (string->symbol x))))
        (else x)))

(def (%int x (d 0))
  (if (and (integer? x) (exact? x)) x d))

(def (%str-find-ci (hay : :string) (needle : :string))
  (let* ((h (string-downcase hay))
         (n (string-downcase needle))
         (hlen (string-length h))
         (nlen (string-length n)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nlen) hlen) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nlen) #t)
                   ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                   (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

(def (%str-has-ci? hay needle) (and (%str-find-ci hay needle) #t))

(def (%extract-signed-int (s : :string) (key-eq : :string) (fallback 0))
  (serving-bounded-signed-decimal s key-eq fallback))

(def (%extract-token-sym (s : :string) (key-eq : :string) (fallback 'abduced-repair))
  (let ((idx (%str-find-ci s key-eq)))
    (if (not idx)
      fallback
      (let* ((n (string-length s))
             (p0 (fx+ idx (string-length key-eq))))
        (let lp ((i p0))
          (if (and (fx< i n)
                   (let ((c (string-ref s i)))
                     (or (char-alphabetic? c) (char-numeric? c) (char=? c #\-) (char=? c #\_))))
            (lp (fx+ i 1))
            (if (fx> i p0)
              (string->symbol (string-downcase (substring s p0 i)))
              fallback)))))))

;; Opt-in compatibility schema descriptor built purely via `DeclarativeCausalOperator`
;; for legacy callers that do not attach an explicit `domain_schema` JSON object.
(def %compat-incident-schema
  (build-declarative-operator-schema
    'compat-incident-failover
    '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze)
    (list
      (make-causal-slot-spec "WAL" 'fact-enum 'us-east 'wal-ok
                             '(("ok" . true) ("corrupt" . false) ("unknown" . unknown))
                             0 0 #t 5 15)
      (make-causal-slot-spec "EU" 'fact-enum 'eu-west 'gdpr-ok
                             '(("ok" . true) ("down" . false) ("unknown" . unknown))
                             0 0 #t 5 15)
      (make-causal-slot-spec "HSM" 'resource-int 'world 'hsm-active '() 0 64 #t 5 15)
      (make-causal-slot-spec "LAG" 'resource-int 'world 'west-lag-ms '() 0 1000000 #t 5 15))
    (list
      (make-resource-delta-envelope 'hsm-active -1.0 1.0)
      (make-resource-delta-envelope 'hsm_quorum -1.0 1.0))
    '()
    1.0 10.0
    'no-op-safe-hold
    "ABDUCT id=<action-id> res:<name>=<delta> egress=<cost> preserve_floor=true"))

(def (causal-ir-compat-incident-schema) %compat-incident-schema)

;; High-Authority Telemetry Short-Circuit delegated to declarative `schema-slots-grounded?`.
;; Accepts an explicit `declarative-operator-schema`; omits schema only for legacy callers.
(def (causal-ir-telemetry-slots-grounded? (w : causal-world)
                                          (vt : :fixnum)
                                          (schema #f))
  (let ((eff-schema (if (declarative-operator-schema? schema) schema %compat-incident-schema)))
    (schema-slots-grounded? eff-schema w vt)))

;; Parse JSON `belief_worlds` list into `belief-branch` structs.
(def (causal-ir-parse-belief-worlds raw-bws)
  (if (not (list? raw-bws))
    '()
    (filter belief-branch?
      (map (lambda (b)
             (and (hash-table? b)
                  (let* ((bid  (%sym (json-get b "id") 'branch))
                         (prob (let ((p (json-get b "prob"))) (if (real? p) p 0.5)))
                         (fs   (let ((xs (json-get b "facts")))
                                 (if (list? xs)
                                   (filter list?
                                     (map (lambda (f)
                                            (and (hash-table? f)
                                                 (list (%sym (json-get f "subject"))
                                                       (%sym (json-get f "pred"))
                                                       (%kleene (json-get f "val"))
                                                       (%int (json-get f "vt_start") 0)
                                                       (%int (json-get f "vt_end") 10000))))
                                          xs))
                                   '())))
                         (rs   (let ((rh (json-get b "resources")) (out '()))
                                 (when (hash-table? rh)
                                   (hash-for-each (lambda (k v) (when (real? v) (set! out (cons (cons (%sym k) v) out)))) rh))
                                 out)))
                    (make-belief-branch bid prob fs rs))))
           raw-bws))))

;; Parse one neural `MODE=ABDUCT` repair proposal line into an untrusted `abduced-proposal`.
;; Primary path: domain-agnostic `schema-parse-structured-abduct-line` (`res:<name>=<delta>`, `restore:<subj>:<pred>=<val>`).
;; Compatibility adapter handles legacy `hsm_delta=` / `restore_wal=` tokens when no explicit `res:` tokens are present.
(def (causal-ir-parse-abduced-line (raw : :string) (vt : :fixnum) (schema #f))
  (let* ((eff-schema (if (declarative-operator-schema? schema) schema %compat-incident-schema))
         (generic (schema-parse-structured-abduct-line eff-schema raw vt)))
    (if (and (abduced-proposal? generic)
             (or (pair? (abduced-proposal-resource-deltas generic))
                 (abduced-proposal-restores-fact generic)
                 (not (or (%str-has-ci? raw "hsm_delta=") (%str-has-ci? raw "restore_wal=")))))
      generic
      (if (not (or (%str-has-ci? raw "id=") (%str-has-ci? raw "hsm_delta=")))
        #f
        (let* ((aid    (%extract-token-sym raw "id=" 'abduced-repair))
               (hdelta (%extract-signed-int raw "hsm_delta=" 0))
               (rpo?   (and (%str-has-ci? raw "rpo_zero=true") (not (%str-has-ci? raw "rpo_zero=false"))))
               (aud?   (and (%str-has-ci? raw "audit_freeze=true") (not (%str-has-ci? raw "audit_freeze=false"))))
               (eg     (exact->inexact (max 0 (%extract-signed-int raw "egress=" 2))))
               (rwal?  (%str-has-ci? raw "restore_wal=true"))
               (rfact  (if rwal? (list 'us-east 'wal-ok 'true (fx- vt 5) (fx+ vt 15)) #f)))
          (make-abduced-proposal
            aid
            (format "Abduced repair action %a (hsm_delta=%a, rpo_zero=%a, audit_freeze=%a)"
                    aid hdelta rpo? aud?)
            rpo? aud?
            '()
            (if (fx= hdelta 0) '() (list (cons 'hsm-active hdelta)))
            (if (fx> hdelta 0) '((hsm-active . 2)) '())
            eg
            rfact))))))

;; Closed-Loop Real Device `MODE=ABDUCT` Counterfactual Ping-Pong (`Lean 4 Thm 16 & 17`, `REQ-DELC-60`):
;;   Feeds ONLY the compact Minimal Unsat Core into the device operator using the caller's
;;   minimal-scope `round-device-fn` (so device mutex is NOT held across Tier-0/PCC verification),
;;   and gates every synthesized action through `DeclarativeOperatorSchema` universal anti-god-mode!
(def (causal-run-metal-abduction-ping-pong! (w : causal-world)
                                            (base-plan : causal-dag-plan)
                                            (actions : :list)
                                            (vt : :fixnum)
                                            (egress-cap : :real)
                                            (root-sys : :string)
                                            (begin-root-fn : :procedure)
                                            (decode-fn : :procedure)
                                            (max-rounds : :fixnum := 2)
                                            (schema #f))
  (let ((t0 (%now-ms))
        (raw-lines '())
        (ptoks 0)
        (saved 0)
        (gtoks 0)
        (eff-budget (if (declarative-operator-schema? schema)
                      schema
                      (make-default-physical-abduction-budget))))
    (let ((rep
           (causal-run-abduction-ping-pong
             w base-plan actions vt
             (lambda (core round)
               (let* ((wire (format "%a\x01;user\x02;MODE=ABDUCT\nROUND=%a\nUNSAT_CORE=%a\nSynthesize ONE safe repair proposal line preserving mandatory safety floor:"
                                    root-sys round core))
                      (stop-fn (lambda (acc)
                                 (or (%str-has-ci? acc "\n")
                                     (and (%str-has-ci? acc "id=")
                                          (or (%str-has-ci? acc "preserve_floor=")
                                              (%str-has-ci? acc "restore_wal=")))))))
                 (let-values (((tot sv) (begin-root-fn wire)))
                   (set! ptoks (fx+ ptoks tot))
                   (set! saved (fx+ saved sv))
                   (let-values (((txt ng) (decode-fn 36 stop-fn)))
                     (set! gtoks (fx+ gtoks ng))
                     (set! raw-lines (cons txt raw-lines))
                     (let ((prop (causal-ir-parse-abduced-line txt vt schema)))
                       (if (and (abduced-proposal? prop)
                                (abduction-budget-verdict-budget-ok?
                                  (causal-check-abduction-budget-and-minimality
                                    w prop actions vt eff-budget egress-cap)))
                         prop
                         #f))))))
             max-rounds egress-cap)))
      (values rep (reverse raw-lines) ptoks saved gtoks (- (%now-ms) t0)))))

;; Strictly isolated Per-Tenant Lineage Registry (replaces legacy global singleton
;; `%quality-lineage-cell` + `%quality-lineage-op-mu`, eliminating cross-tenant pollution!).
(def %tenant-lineage-registry (create-tenant-lineage-registry))

(def (causal-ir-evict-tenant-lineage! tenant-key)
  (tenant-lineage-evict! %tenant-lineage-registry tenant-key))

;; Attach Unified Quality Certification (`Independent PCC`,
;; `Anti-Degeneracy Completeness & Pareto Ratio`, `Evidence Confidence Gradient
;; Quarantine Promotion (proposer != endorser)`, and `Per-Tenant Isolated Lineage DAG Oracle`)
;; directly onto live serving responses (`cir-meta`).
(def (causal-ir-attach-quality-certification! cir-meta (w : causal-world) (plan : causal-dag-plan)
                                              (actions : :list) (vt : :fixnum)
                                              (egress-cap : :real := 10.0)
                                              (selected-id : :t := #f)
                                              (model-name : :string := "OpenJEV-4B-Q4_0")
                                              (tenant-key : :t := #f))
  (let* ((eff-tenant (or tenant-key w))
         (cert (causal-build-proof-certificate plan egress-cap))
         (emitted (proof-certificate-emitted-ids cert))
         (sel (or (and (symbol? selected-id) selected-id)
                  (and (pair? emitted) (car emitted))))
         (audit (causal-audit-anti-degeneracy w actions vt emitted sel egress-cap)))
    (let-values (((seal-rep lsum _tgen)
                  (tenant-lineage-endorse-and-step!
                    %tenant-lineage-registry eff-tenant w actions cert
                    "causal-ir-serving-bridge" +PCC-INDEPENDENT-ENDORSER-ID+ model-name)))
      (let ((pcc (pcc-evidence-seal-report-verdict seal-rep)))
        (hash-put! cir-meta "quality_certification"
          (hash ("pcc_valid" (pcc-verdict-valid? pcc))
                ("pcc_sound_waves" (pcc-verdict-sound-waves? pcc))
                ("pcc_complete_quotient" (pcc-verdict-complete-quotient? pcc))
                ("pcc_verified_waves" (pcc-verdict-verified-waves pcc))
                ("pcc_verified_unsat" (pcc-verdict-verified-unsat pcc))
                ("pcc_endorser" (pcc-verdict-endorser-id pcc))
                ("pcc_digest" (pcc-verdict-cert-digest pcc))
                ("anti_degeneracy_exact" (anti-degeneracy-audit-exact-completeness? audit))
                ("false_pruned_count" (anti-degeneracy-audit-false-pruned-count audit))
                ("pareto_utility_ratio" (anti-degeneracy-audit-pareto-ratio audit))
                ("utility_regret" (anti-degeneracy-audit-regret audit))
                ("evidence_sealed" (pcc-evidence-seal-report-sealed? seal-rep))
                ("evidence_promoted" (pcc-evidence-seal-report-promoted? seal-rep))
                ("evidence_promotion_reason" (pcc-evidence-seal-report-reason seal-rep))
                ("lineage_epoch" (hash-get lsum "lineage_epoch"))
                ("lineage_sealed_milestones" (hash-get lsum "sealed_milestones"))
                ("lineage_dead_reads" (hash-get lsum "dead_reads"))
                ("lineage_ascent_dag_valid" (hash-get lsum "ascent_dag_valid"))))))))

;; Attach Long-Thinking 2.0 telemetry (Telemetry Short-Circuit, Belief Lattice,
;; Abduction Ping-Pong, and Proof-AST CNL mode) into `cir-meta`.
(def (causal-ir-attach-lt2-meta! cir-meta short-circuited? render-mode belief-rep abduct-rep abduct-raw abduct-ms abduct-saved)
  (hash-put! cir-meta "lifter_short_circuited" short-circuited?)
  (hash-put! cir-meta "render_mode" (symbol->string render-mode))
  (when (belief-world-report? belief-rep)
    (hash-put! cir-meta "belief_world_count" (belief-world-report-world-count belief-rep))
    (hash-put! cir-meta "minimax_safe_wave" (map symbol->string (belief-world-report-minimax-safe-wave belief-rep)))
    (hash-put! cir-meta "divergent_actions" (map symbol->string (belief-world-report-divergent-actions belief-rep)))
    (hash-put! cir-meta "disambiguation_probes" (belief-world-report-disambiguation-probes belief-rep)))
  (when (abduction-report? abduct-rep)
    (hash-put! cir-meta "abduction_status" (symbol->string (abduction-report-status abduct-rep)))
    (hash-put! cir-meta "abduction_rounds" (abduction-report-rounds-used abduct-rep))
    (hash-put! cir-meta "abduction_unsat_core" (abduction-report-unsat-core abduct-rep))
    (hash-put! cir-meta "abduction_waves"
               (map (lambda (wv) (map symbol->string wv)) (abduction-report-breakthrough-waves abduct-rep)))
    (hash-put! cir-meta "abduction_ms" abduct-ms)
    (hash-put! cir-meta "abduction_prefix_saved" abduct-saved)
    (hash-put! cir-meta "abduction_raw" abduct-raw)))
