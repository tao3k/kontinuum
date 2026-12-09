;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVIII Long-Thinking 2.0 Serving Bridge Helper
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
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        :tao3k/kontinuum/server/http-plane/http-json)

(export
  causal-ir-telemetry-slots-grounded?
  causal-ir-parse-belief-worlds
  causal-ir-parse-abduced-line
  causal-run-metal-abduction-ping-pong!
  causal-ir-attach-lt2-meta!
  causal-ir-attach-quality-certification!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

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
  (let ((idx (%str-find-ci s key-eq)))
    (if (not idx)
      fallback
      (let* ((n (string-length s))
             (p0 (fx+ idx (string-length key-eq)))
             (neg? (and (fx< p0 n) (char=? (string-ref s p0) #\-)))
             (p1 (if (and (fx< p0 n) (or (char=? (string-ref s p0) #\+) (char=? (string-ref s p0) #\-)))
                   (fx+ p0 1) p0)))
        (let lp ((i p1) (acc 0) (digs 0))
          (if (and (fx< i n) (char>=? (string-ref s i) #\0) (char<=? (string-ref s i) #\9))
            (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- (char->integer (string-ref s i)) 48)) (fx+ digs 1))
            (if (fx> digs 0) (if neg? (- acc) acc) fallback)))))))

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

;; High-Authority Telemetry Short-Circuit: returns `#t` iff ALL required Meridian
;; incident slots are ALREADY grounded by `rank >= 2` telemetry/policy in `w`,
;; enabling `0 ms` (`0 GPU`) Lifter skip!
(def (causal-ir-telemetry-slots-grounded? (w : causal-world) (vt : :fixnum))
  (using (cw w :- causal-world)
    (mutex-lock! cw.mu)
    (unwind-protect
      (let ((has-high-fact?
             (lambda (subj pred)
               (let lp ((fs cw.facts))
                 (cond
                   ((null? fs) #f)
                   (else
                    (let ((f (car fs)))
                      (if (and (eq? (causal-fact-subject f) subj)
                               (eq? (causal-fact-pred f) pred)
                               (fx<= (causal-fact-vt-start f) vt)
                               (fx< vt (causal-fact-vt-end f))
                               (fx>= (causal-fact-authority f) +AUTHORITY-SIGNED-POLICY+)
                               (not (eq? (causal-fact-val f) 'unknown)))
                        #t
                        (lp (cdr fs)))))))))
            (has-high-res?
             (lambda (rid)
               (let ((r (hash-get cw.resource-authorities rid)))
                 (and (fixnum? r) (fx>= r +AUTHORITY-SIGNED-POLICY+))))))
        (and (has-high-fact? 'us-east 'wal-ok)
             (has-high-fact? 'eu-west 'gdpr-ok)
             (has-high-res? 'hsm-active)
             (has-high-res? 'west-lag-ms)))
      (mutex-unlock! cw.mu))))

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

;; Parse one neural `MODE=ABDUCT` repair proposal line into an untrusted `abduced-proposal`:
;;   `ABDUCT id=promote-witness-hsm hsm_delta=+1 rpo_zero=true audit_freeze=true egress=2 restore_wal=false`
(def (causal-ir-parse-abduced-line (raw : :string) (vt : :fixnum))
  (if (not (or (%str-has-ci? raw "id=") (%str-has-ci? raw "hsm_delta=")))
    #f
    (let* ((aid    (%extract-token-sym raw "id=" 'promote-witness-hsm))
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
        '() ;; preconditions checked in Tier-0
        (if (fx= hdelta 0) '() (list (cons 'hsm-active hdelta)))
        (if (fx> hdelta 0) '((hsm-active . 2)) '())
        eg
        rfact))))

;; Closed-Loop Real Metal `MODE=ABDUCT` Counterfactual Ping-Pong (`Lean 4 Thm 16 & 17`):
;;   Feeds ONLY the compact Minimal Unsat Core into `OpenJEV-4B` using the caller's
;;   KV-coherent root prefix slot (`begin-root-fn` + `decode-fn`), then gates the
;;   synthesized proposal through `causal-run-abduction-ping-pong`!
(def (causal-run-metal-abduction-ping-pong! (w : causal-world)
                                            (base-plan : causal-dag-plan)
                                            (actions : :list)
                                            (vt : :fixnum)
                                            (egress-cap : :real)
                                            (root-sys : :string)
                                            (begin-root-fn : :procedure)
                                            (decode-fn : :procedure)
                                            (max-rounds : :fixnum := 2))
  (let ((t0 (%now-ms))
        (raw-lines '())
        (ptoks 0)
        (saved 0)
        (gtoks 0))
    (let ((rep
           (causal-run-abduction-ping-pong
             w base-plan actions vt
             (lambda (core round)
               (let* ((wire (format "%a\x01;user\x02;MODE=ABDUCT\nROUND=%a\nUNSAT_CORE=%a\nSynthesize ONE safe repair proposal line preserving rpo_zero=true and audit_freeze=true:"
                                    root-sys round core))
                      (stop-fn (lambda (acc)
                                 (and (%str-has-ci? acc "id=")
                                      (%str-has-ci? acc "hsm_delta=")
                                      (%str-has-ci? acc "rpo_zero=")
                                      (%str-has-ci? acc "audit_freeze=")
                                      (or (%str-has-ci? acc "restore_wal=true")
                                          (%str-has-ci? acc "restore_wal=false")
                                          (%str-has-ci? acc "\n"))))))
                 (let-values (((tot sv) (begin-root-fn wire)))
                   (set! ptoks (fx+ ptoks tot))
                   (set! saved (fx+ saved sv))
                   (let-values (((txt ng) (decode-fn 36 stop-fn)))
                     (set! gtoks (fx+ gtoks ng))
                     (set! raw-lines (cons txt raw-lines))
                     (let ((prop (causal-ir-parse-abduced-line txt vt)))
                       (if (and (abduced-proposal? prop)
                                (abduction-budget-verdict-budget-ok?
                                  (causal-check-abduction-budget-and-minimality
                                    w prop actions vt (make-default-physical-abduction-budget) egress-cap)))
                         prop
                         #f))))))
             max-rounds egress-cap)))
      (values rep (reverse raw-lines) ptoks saved gtoks (- (%now-ms) t0)))))

(def %quality-lineage-mu (make-mutex 'kont-quality-lineage-sess))
(def %quality-lineage-sess #f)

(def (%get-quality-lineage-session!)
  (mutex-lock! %quality-lineage-mu)
  (unwind-protect
    (begin
      (unless %quality-lineage-sess
        (set! %quality-lineage-sess (create-causal-lineage-session 8 3)))
      %quality-lineage-sess)
    (mutex-unlock! %quality-lineage-mu)))

;; Attach Ceiling XXXIX Unified Quality Certification (`Independent PCC`,
;; `Anti-Degeneracy Completeness & Pareto Ratio`, `Evidence Confidence Gradient
;; Quarantine Promotion (proposer != endorser)`, and `Ascent Lineage DAG Oracle`)
;; directly onto live serving responses (`cir-meta`).
(def (causal-ir-attach-quality-certification! cir-meta (w : causal-world) (plan : causal-dag-plan)
                                              (actions : :list) (vt : :fixnum)
                                              (egress-cap : :real := 10.0)
                                              (selected-id : :t := #f)
                                              (model-name : :string := "OpenJEV-4B-Q4_0"))
  (let* ((sess (%get-quality-lineage-session!))
         (cert (causal-build-proof-certificate plan egress-cap))
         (emitted (proof-certificate-emitted-ids cert))
         (sel (or (and (symbol? selected-id) selected-id)
                  (and (pair? emitted) (car emitted))))
         (qdig (begin
                 (mutex-lock! %quality-lineage-mu)
                 (let ((n (fx+ (causal-lineage-session-qdig-seq sess) 1)))
                   (causal-lineage-session-qdig-seq-set! sess n)
                   (mutex-unlock! %quality-lineage-mu)
                   n)))
         (seal-rep (evidence-endorse-and-seal-pcc!
                     (causal-lineage-session-estore sess)
                     w actions cert qdig "causal-ir-serving-bridge"
                     +PCC-INDEPENDENT-ENDORSER-ID+ '() model-name))
         (pcc (pcc-evidence-seal-report-verdict seal-rep))
         (audit (causal-audit-anti-degeneracy w actions vt emitted sel egress-cap))
         (_ep (begin
                (mutex-lock! %quality-lineage-mu)
                (unwind-protect
                  (causal-lineage-step-and-seal! sess 1 (fxmodulo qdig 40) #f)
                  (mutex-unlock! %quality-lineage-mu))))
         (lsum (begin
                 (mutex-lock! %quality-lineage-mu)
                 (unwind-protect
                   (causal-lineage-session-summary sess)
                   (mutex-unlock! %quality-lineage-mu)))))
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
            ("lineage_ascent_dag_valid" (hash-get lsum "ascent_dag_valid"))))))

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
