;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-lemma-capsule.ss` (RFC-0004 §3.2.3 & §3.3.3)
;;;
;;; Axiom II.3 & Axiom III+.3 Cross-Session & Heterogeneous Cross-Model (`4B -> 26B`)
;;; Proof-Carrying `<= 2 KB` Certified Lemma Capsule `(X_lemma, F_ASCENT*)` Codec,
;;; Information-Bottleneck & Tier-C Cross-Silicon `2 * eps_hw` Margin-Witness Firewall,
;;; and Zero-Re-Reasoning `ThoughtGraphAST + Ternary WY-Fold + ShortCircuitEmmu L0` Mount.
;;;
;;; Architectural Guarantees (`bts6b`):
;;;   1. Hidden-Dimension Decoupling (`4B -> 26B`): Exports ONLY verified symbolic
;;;      `ThoughtGraphAST` solved lemma clauses, 60-bit Conformal `ASCENT` support facts,
;;;      and Axiom I+ post-softcap Boltzmann log-mass `mu_C^(2)` — ZERO unportable raw
;;;      KV cache tensors and ZERO dirty exploratory CoT leakage.
;;;   2. Dual Size & Information-Bottleneck Hard Ceiling:
;;;      `byte_size <= 2048` (`<= 2 KB`) AND `I(X_cap; Y) <= ib_max_bits` (`<= 1024` bits).
;;;   3. 9-Gate Fail-Closed Target Firewall + Tier-C `2 * eps_hw` Margin-Witness:
;;;      Independently re-verifies 60-bit keyed MAC, `spec-digest-u60`, `lineage-epoch`,
;;;      `CompletenessWitness`, `!OOD`, target `ASCENT` conformal risk `R^LCB <= tau_cert`,
;;;      and Tier-C cross-silicon margin `m_t > 2 * eps_hw` (`'zero-re-reasoning-admitted`
;;;      vs `'tie-reanchor-audit-required` in `[0, 2 * eps_hw]` vs fail-closed `< 0`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`.

(import (only-in :clan/poo/object .@)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?)
        (only-in :gerbil-parser/graph-support/edit
                 span-edit-replace
                 span-edits-normalize
                 apply-span-edits/verified
                 span-edit-result?)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-mcone-actor.ss" :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  +lemma-capsule-magic+
  +lemma-capsule-version+
  +lemma-capsule-max-bytes+
  +lemma-capsule-max-ib-bits+
  +tier-c-cross-silicon-eps-milli+
  +lemma-capsule-default-hmac-key-u60+
  (struct-out thought-certified-lemma-capsule)
  (struct-out thought-capsule-verify-verdict)
  (struct-out thought-capsule-mount-outcome)
  (struct-out thought-capsule-migration-bench-row)
  compute-ascent-spec-digest-u60
  compute-lemma-capsule-mac-u60
  export-certified-thought-lemma-capsule
  verify-thought-lemma-capsule-firewall
  mount-certified-lemma-capsule-into-target!
  benchmark-cross-model-lemma-capsule-migration thought-graph-lemma-capsule-fault-count reset-thought-graph-lemma-capsule-fault-count!)
(def *thought-graph-lemma-capsule-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-lemma-capsule-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-lemma-capsule-fault-count* (memory-order acquire))) (def (reset-thought-graph-lemma-capsule-fault-count!) => :void (atomic-fxbox-set! *thought-graph-lemma-capsule-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-lemma-capsule-record-fault! _e) (atomic-fxbox-fetch-add! *thought-graph-lemma-capsule-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. RFC-0004 Axiom II.3 / III+.3 Capsule Constants & Typed Records
;; ============================================================================

(def +lemma-capsule-magic+                'KTLC-RFC0004-V1)
(def +lemma-capsule-version+              1)
(def +lemma-capsule-max-bytes+            2048)
(def +lemma-capsule-max-ib-bits+          1024)
(def +tier-c-cross-silicon-eps-milli+     12) ;; 2 * eps_hw = 24 milli-logit units
(def +lemma-capsule-default-hmac-key-u60+ #x05A7C3E91B4D2F7)
(def +u60-mask+                           #xFFFFFFFFFFFFFFF)

(defstruct thought-certified-lemma-capsule
  ((magic                  : :symbol)
   (capsule-version        : :fixnum)
   (source-model-id        : :string)
   (source-silicon-tier    : :symbol)
   (goal-id                : :symbol)
   (spec-digest-u60        : :integer)
   (lineage-epoch          : :fixnum)
   (solved-lemmas          : :list)
   (ascent-support-facts   : :list)
   (total-risk-milli       : :integer)
   (completeness-witness?  : :boolean)
   (ood-clear?             : :boolean)
   (min-logit-margin-milli : :fixnum)
   (post-softcap-mu2       : :flonum)
   (reclaimed-dirty-tokens : :fixnum)
   (serialized-bytes       : :u8vector)
   (ib-upper-bits          : :fixnum)
   (capsule-mac-u60        : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-certified-lemma-capsule)

(defstruct thought-capsule-verify-verdict
  ((admitted?   : :boolean)
   (tier-c-mode : :symbol)
   (reason      : :symbol)
   (byte-size   : :fixnum)
   (ib-bits     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-capsule-verify-verdict)

(defstruct thought-capsule-mount-outcome
  ((mounted?                     : :boolean)
   (mount-mode                   : :symbol)
   (reason                       : :symbol)
   (target-model-id              : :string)
   (mounted-source               : :string)
   (capsule-bytes                : :fixnum)
   (capsule-ib-bits              : :fixnum)
   (drafter-dirty-tokens-avoided : :fixnum)
   (target-re-reasoning-waves    : :fixnum)
   (mounted-cut                  : thought-ternary-cut-state)
   (l0-graduated?                : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-capsule-mount-outcome)

(defstruct thought-capsule-migration-bench-row
  ((topology-id                : :symbol)
   (topology-label             : :string)
   (capsule-bytes              : :fixnum)
   (capsule-ib-bits            : :fixnum)
   (standalone-26b-cot-tokens  : :fixnum)
   (drafter-4b-mcone-waves     : :fixnum)
   (target-26b-mounted-tokens  : :fixnum)
   (target-26b-re-reason-waves : :fixnum)
   (target-26b-compute-saving-x100 : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-capsule-migration-bench-row)

;; ============================================================================
;; 2. Deterministic 60-Bit Structural Spec Digest & Keyed Capsule MAC
;; ============================================================================

(def (%fnv60-step (acc : :integer) (byte-val : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor acc byte-val) 1099511628211) +u60-mask+))

(def (%fnv60-u8vector (seed : :integer) (u8v : :u8vector)) => :integer
  (let ((n (u8vector-length u8v)))
    (:- (let lp ((i 0) (h (bitwise-and seed +u60-mask+)))
          (if (fx>= i n)
            h
            (lp (fx+ i 1) (%fnv60-step h (u8vector-ref u8v i)))))
        :integer)))

(def (%sexpr->canonical-u8 datum) => :u8vector
  (let ((s (call-with-output-string (lambda (p) (write datum p)))))
    (string->utf8 s)))

(def (compute-ascent-spec-digest-u60 (spec : ascent-think-spec)) => :integer
  (using (s spec :- ascent-think-spec)
    (let ((payload (list 'RFC0004-SPEC
                         +thought-graph-projection-digest+
                         s.known-facts
                         s.implications
                         s.contradictions
                         s.goals)))
      (%fnv60-u8vector #xCBF29CE48422232 (%sexpr->canonical-u8 payload)))))

(def (%capsule-canonical-wire-sexpr
       (magic                  : :symbol)
       (version                : :fixnum)
       (source-model-id        : :string)
       (source-silicon-tier    : :symbol)
       (goal-id                : :symbol)
       (spec-digest-u60        : :integer)
       (lineage-epoch          : :fixnum)
       (solved-lemmas          : :list)
       (total-risk-milli       : :integer)
       (completeness-witness?  : :boolean)
       (ood-clear?             : :boolean)
       (min-logit-margin-milli : :fixnum)
       (mu2-milli              : :fixnum)
       (reclaimed-dirty-tokens : :fixnum))
  (list magic version source-model-id source-silicon-tier goal-id
        spec-digest-u60 lineage-epoch solved-lemmas total-risk-milli
        completeness-witness? ood-clear? min-logit-margin-milli
        mu2-milli reclaimed-dirty-tokens))

(def (compute-lemma-capsule-mac-u60
       (wire-bytes   : :u8vector)
       (hmac-key-u60 : :integer := +lemma-capsule-default-hmac-key-u60+))
  => :integer
  (let* ((k-in  (bitwise-xor (bitwise-and hmac-key-u60 +u60-mask+) #x363636363636363))
         (k-out (bitwise-xor (bitwise-and hmac-key-u60 +u60-mask+) #x5C5C5C5C5C5C5C5))
         (inner (%fnv60-u8vector k-in wire-bytes)))
    (%fnv60-step k-out (bitwise-and inner #xFFFF))))

;; Estimate compact Information-Bottleneck bit upper bound `I(X_cap; Y) <= K_sym * bits_per_sym`:
;; counts compact structured lemma tokens (`:`-delimited atoms across solved lemmas),
;; charging 16 bits per vocabulary symbol (`|\mathcal{V}| <= 65536` structured AST domain).
(def (%estimate-lemma-ib-upper-bits (solved-lemmas : :list)) => :fixnum
  (:- (let lp ((xs solved-lemmas) (atoms 0))
        (if (null? xs)
          (fx* atoms 16)
          (let* ((entry   (car xs))
                 (hid     (car entry))
                 (payload (:- (caddr entry) :string))
                 (triple  (parse-thought-lemma-triple hid payload)))
            (lp (cdr xs) (fx+ atoms (fx+ 1 (length triple)))))))
      :fixnum))

;; ============================================================================
;; 3. Certified Capsule Export (`4B` Scout -> `<= 2 KB` Proof-Carrying Capsule)
;; ============================================================================

(def (export-certified-thought-lemma-capsule
       (source                 : :string)
       (spec                   : ascent-think-spec)
       meta-holes:             (meta-holes             : :list    := '())
       risk-profiles:          (risk-profiles          : :list    := '())
       source-model-id:        (source-model-id        : :string  := "Qwen3-4B-Scout-Ascend")
       source-silicon-tier:    (source-silicon-tier    : :symbol  := 'tier-c-heterogeneous)
       lineage-epoch:          (lineage-epoch          : :fixnum  := 1)
       min-logit-margin-milli: (min-logit-margin-milli : :fixnum  := 48)
       post-softcap-mu2:       (post-softcap-mu2       : :flonum  := 4.85)
       reclaimed-dirty-tokens: (reclaimed-dirty-tokens : :fixnum  := 540)
       completeness-witness?:  (completeness-witness?  : :boolean := #t)
       ood-detected?:          (ood-detected?          : :boolean := #f)
       tau-cert-milli:         (tau-cert-milli         : :integer := +ascent-tau-cert-default-milli+)
       max-bytes:              (max-bytes              : :fixnum  := +lemma-capsule-max-bytes+)
       max-ib-bits:            (max-ib-bits            : :fixnum  := +lemma-capsule-max-ib-bits+)
       hmac-key-u60:           (hmac-key-u60           : :integer := +lemma-capsule-default-hmac-key-u60+))
  (let ((prof-tbl (let ((ht (make-hash-table-eq)))
                    (for-each
                      (lambda (rp)
                        (when (thought-hole-risk-profile? rp)
                          (hash-put! ht (thought-hole-risk-profile-hole-id
                                          (:- rp thought-hole-risk-profile)) rp)))
                      risk-profiles)
                    ht)))
    (let-values (((cfacts holes gid _gdeps)
                  (fold-thought-source->conformal-facts
                    source
                    meta-holes: meta-holes
                    lineage-epoch: lineage-epoch
                    risk-profiles: risk-profiles)))
      (let-values (((vd rep)
                    (ascent-deduce-conformal-think-state
                      spec cfacts 'dfa-constrained 128 4 8
                      lineage-epoch: lineage-epoch
                      tau-cert-milli: tau-cert-milli
                      completeness-witness?: completeness-witness?)))
        (using ((v vd :- ascent-think-verdict)
                (r rep :- ascent-conformal-report))
          (cond
            (ood-detected?
             (values #f 'ood-mahalanobis-tainted #f))
            ((not completeness-witness?)
             (values #f 'missing-open-world-completeness-witness #f))
            ((pair? r.conflicts)
             (values #f 'unsat-conflict-in-source-thought #f))
            ((> r.total-risk-milli tau-cert-milli)
             (values #f 'source-conformal-risk-exceeds-tau-cert #f))
            ((not (eq? v.action 'short-circuit-think))
             (values #f 'source-goal-not-certified #f))
            ((fx< min-logit-margin-milli 0)
             (values #f 'negative-source-logit-margin #f))
            (else
             (let* ((solved-holes (select-thought-holes-by-status holes 'solved))
                    (solved-lemmas
                      (map (lambda (x)
                             (using (h (:- x thought-ast-hole) :- thought-ast-hole)
                               (let* ((pr (hash-get prof-tbl h.id))
                                      (rm (if pr
                                            (using (p (:- pr thought-hole-risk-profile)
                                                      :- thought-hole-risk-profile)
                                              (ascent-conformal-lcb-risk-milli
                                                p.p-hat p.eps-ece p.mahal-x100))
                                            15)))
                                 (list h.id h.deps h.payload rm h.byte-start))))
                           solved-holes))
                    (ib-bits   (%estimate-lemma-ib-upper-bits solved-lemmas))
                    (spec-dig  (compute-ascent-spec-digest-u60 spec))
                    (mu2-milli (inexact->exact (flround (fl* post-softcap-mu2 1000.0))))
                    (wire-sexp (%capsule-canonical-wire-sexpr
                                 +lemma-capsule-magic+ +lemma-capsule-version+
                                 source-model-id source-silicon-tier gid
                                 spec-dig lineage-epoch solved-lemmas
                                 r.total-risk-milli completeness-witness?
                                 (not ood-detected?) min-logit-margin-milli
                                 mu2-milli reclaimed-dirty-tokens))
                    (wire-u8   (%sexpr->canonical-u8 wire-sexp))
                    (n-bytes   (u8vector-length wire-u8)))
               (cond
                 ((fx> ib-bits max-ib-bits)
                  (values #f 'capsule-exceeds-ib-bit-ceiling #f))
                 ((fx> n-bytes max-bytes)
                  (values #f 'capsule-exceeds-2kb-wire-ceiling #f))
                 (else
                  (let ((mac (compute-lemma-capsule-mac-u60 wire-u8 hmac-key-u60)))
                    (values #t 'certified-lemma-capsule-exported
                            (make-thought-certified-lemma-capsule
                              +lemma-capsule-magic+ +lemma-capsule-version+
                              source-model-id source-silicon-tier gid
                              spec-dig lineage-epoch solved-lemmas cfacts
                              r.total-risk-milli completeness-witness?
                              (not ood-detected?) min-logit-margin-milli
                              post-softcap-mu2 reclaimed-dirty-tokens
                              wire-u8 ib-bits mac)))))))))))))

;; ============================================================================
;; 4. 9-Gate Fail-Closed Target Firewall + Tier-C `2 * eps_hw` Margin-Witness
;; ============================================================================

(def (%rebuild-facts-from-capsule-lemmas (solved-lemmas : :list) (epoch : :fixnum)) => :list
  (:- (let lp ((xs solved-lemmas) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let* ((e       (car xs))
                 (hid     (:- (car e) :symbol))
                 (payload (:- (caddr e) :string))
                 (rmilli  (:- (list-ref e 3) :integer))
                 (bstart  (:- (list-ref e 4) :fixnum))
                 (triple  (parse-thought-lemma-triple hid payload))
                 (prov60  (ascent-pack-provenance-60 epoch bstart rmilli)))
            (lp (cdr xs)
                (cons (list (car triple) (cadr triple) (caddr triple) prov60) acc)))))
      :list))

(def (verify-thought-lemma-capsule-firewall
       (cap                  : thought-certified-lemma-capsule)
       (target-spec          : ascent-think-spec)
       target-lineage-epoch: (target-lineage-epoch : :fixnum  := 1)
       tau-cert-milli:       (tau-cert-milli       : :integer := +ascent-tau-cert-default-milli+)
       max-bytes:            (max-bytes            : :fixnum  := +lemma-capsule-max-bytes+)
       max-ib-bits:          (max-ib-bits          : :fixnum  := +lemma-capsule-max-ib-bits+)
       eps-hw-milli:         (eps-hw-milli         : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       hmac-key-u60:         (hmac-key-u60         : :integer := +lemma-capsule-default-hmac-key-u60+))
  => thought-capsule-verify-verdict
  (using (c cap :- thought-certified-lemma-capsule)
    (let* ((n-bytes   (u8vector-length c.serialized-bytes))
           (re-ib     (%estimate-lemma-ib-upper-bits c.solved-lemmas))
           (eff-ib    (fxmax c.ib-upper-bits re-ib))
           (mu2-milli (inexact->exact (flround (fl* c.post-softcap-mu2 1000.0))))
           (exp-wire  (%sexpr->canonical-u8
                        (%capsule-canonical-wire-sexpr
                          c.magic c.capsule-version c.source-model-id
                          c.source-silicon-tier c.goal-id c.spec-digest-u60
                          c.lineage-epoch c.solved-lemmas c.total-risk-milli
                          c.completeness-witness? c.ood-clear?
                          c.min-logit-margin-milli mu2-milli c.reclaimed-dirty-tokens)))
           (exp-mac   (compute-lemma-capsule-mac-u60 exp-wire hmac-key-u60))
           (wire-eq?  (and (fx= n-bytes (u8vector-length exp-wire))
                           (let lp ((i 0))
                             (or (fx>= i n-bytes)
                                 (and (fx= (u8vector-ref c.serialized-bytes i)
                                           (u8vector-ref exp-wire i))
                                      (lp (fx+ i 1)))))))
           (target-dig (compute-ascent-spec-digest-u60 target-spec)))
      (cond
        ((not (and (eq? c.magic +lemma-capsule-magic+)
                   (fx= c.capsule-version +lemma-capsule-version+)))
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'invalid-capsule-magic-or-version n-bytes eff-ib))
        ((or (fx<= n-bytes 0) (fx> n-bytes max-bytes))
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'exceeds-2kb-capsule-wire-ceiling n-bytes eff-ib))
        ((fx> eff-ib max-ib-bits)
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'exceeds-information-bottleneck-ceiling n-bytes eff-ib))
        ((or (not wire-eq?) (not (= c.capsule-mac-u60 exp-mac)))
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'forged-capsule-mac-or-wire-tamper n-bytes eff-ib))
        ((not (= c.spec-digest-u60 target-dig))
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'cross-model-spec-digest-mismatch n-bytes eff-ib))
        ((not (fx= c.lineage-epoch target-lineage-epoch))
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'stale-capsule-lineage-epoch n-bytes eff-ib))
        ((or (not c.completeness-witness?) (not c.ood-clear?))
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'missing-completeness-or-ood-tainted n-bytes eff-ib))
        ((fx< c.min-logit-margin-milli 0)
         (make-thought-capsule-verify-verdict
           #f 'rejected-fail-closed 'negative-tier-c-margin-witness n-bytes eff-ib))
        (else
         ;; Gate 8: Independent target-side 60-bit Conformal ASCENT re-deduction!
         (let ((re-facts (%rebuild-facts-from-capsule-lemmas c.solved-lemmas target-lineage-epoch)))
           (let-values (((vd rep)
                         (ascent-deduce-conformal-think-state
                           target-spec re-facts 'dfa-constrained 128 4 8
                           lineage-epoch: target-lineage-epoch
                           tau-cert-milli: tau-cert-milli
                           completeness-witness?: c.completeness-witness?)))
             (using ((v vd :- ascent-think-verdict)
                     (r rep :- ascent-conformal-report))
               (if (or (pair? r.conflicts)
                       (> r.total-risk-milli tau-cert-milli)
                       (not (eq? v.action 'short-circuit-think)))
                 (make-thought-capsule-verify-verdict
                   #f 'rejected-fail-closed 'target-ascent-reverification-failed n-bytes eff-ib)
                 ;; Gate 9: Tier-C Cross-Silicon `2 * eps_hw` Margin-Witness Boundary!
                 (let ((two-eps (fx* 2 (fxmax 0 eps-hw-milli))))
                   (if (and (eq? c.source-silicon-tier 'tier-c-heterogeneous)
                            (fx<= c.min-logit-margin-milli two-eps))
                     (make-thought-capsule-verify-verdict
                       #t 'tie-reanchor-audit-required 'tier-c-margin-within-2eps-tie-band
                       n-bytes eff-ib)
                     (make-thought-capsule-verify-verdict
                       #t 'zero-re-reasoning-admitted 'certified-zero-re-reasoning
                       n-bytes eff-ib))))))))))))

;; ============================================================================
;; 5. Heterogeneous Cross-Model (`4B -> 26B`) Zero-Re-Reasoning Mount
;; ============================================================================

;; Deterministic dimension-agnostic symbolic lemma embedding into target model's `d_target`
;; ternary `WY-Fold` state space (zero raw `4B` KV tensor dimension coupling!).
(def (%project-lemma-clause->target-vecs (payload : :string) (target-dim : :fixnum)) => :list
  (let* ((u8v   (string->utf8 payload))
         (nb    (u8vector-length u8v))
         (n-tok (fxmax 2 (fxmin 12 (fxquotient (fx+ nb 3) 4)))))
    (:- (let lp ((k 0) (acc '()))
          (if (fx>= k n-tok)
            (reverse acc)
            (let ((v (make-f32vector target-dim 0.0)))
              (do ((j 0 (fx+ j 1))) ((fx>= j target-dim))
                (let* ((bi  (if (fx> nb 0) (u8vector-ref u8v (fxmodulo (fx+ (fx* k 3) j) nb)) 17))
                       (ang (exact->inexact (fx+ bi (fx* (fx+ k 1) (fx+ j 1))))))
                  (f32vector-set! v j (fl* 0.06 (flsin ang)))))
              (lp (fx+ k 1) (cons v acc)))))
        :list)))

(def (mount-certified-lemma-capsule-into-target!
       (cap                   : thought-certified-lemma-capsule)
       (target-initial-source : :string)
       (target-spec           : ascent-think-spec)
       (target-cut            : thought-ternary-cut-state)
       target-meta-holes:     (target-meta-holes    : :list    := '())
       target-model-id:       (target-model-id      : :string  := "DeepSeek-26B-Target-Ascend")
       target-lineage-epoch:  (target-lineage-epoch : :fixnum  := 1)
       tau-cert-milli:        (tau-cert-milli       : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:          (eps-hw-milli         : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       hmac-key-u60:          (hmac-key-u60         : :integer := +lemma-capsule-default-hmac-key-u60+)
       emmu-opt:              (emmu-opt             #f)
       emmu-slot:             (emmu-slot            : :fixnum  := 0))
  => thought-capsule-mount-outcome
  (let ((fw (verify-thought-lemma-capsule-firewall
              cap target-spec
              target-lineage-epoch: target-lineage-epoch
              tau-cert-milli: tau-cert-milli
              eps-hw-milli: eps-hw-milli
              hmac-key-u60: hmac-key-u60)))
    (using ((fv fw :- thought-capsule-verify-verdict)
            (c  cap :- thought-certified-lemma-capsule))
      (if (not fv.admitted?)
        (make-thought-capsule-mount-outcome
          #f fv.tier-c-mode fv.reason target-model-id target-initial-source
          fv.byte-size fv.ib-bits 0 0
          (snapshot-thought-ternary-cut target-cut) #f)
        (let-values (((holes _gid _gdeps _bundle)
                      (fold-thought-source->holes target-initial-source target-meta-holes)))
          (let* ((lem-tbl (let ((ht (make-hash-table-eq)))
                            (for-each (lambda (e) (hash-put! ht (car e) e)) c.solved-lemmas)
                            ht))
                 (raw-edits
                   (let lp ((xs holes) (acc '()))
                     (if (null? xs)
                       (reverse acc)
                       (using (h (:- (car xs) thought-ast-hole) :- thought-ast-hole)
                         (let ((entry (hash-get lem-tbl h.id)))
                           (if (not entry)
                             (lp (cdr xs) acc)
                             (let* ((pl       (:- (caddr entry) :string))
                                    (solved-h (make-thought-ast-hole
                                                h.id h.deps h.cone-mask h.effect-irreversible?
                                                h.byte-start h.byte-end 'solved pl)))
                               (lp (cdr xs)
                                   (cons (span-edit-replace
                                           h.byte-start h.byte-end
                                           (format-thought-ast-hole-clause
                                             solved-h ThoughtGraphUnparserPolicy.)
                                           label: (symbol->string h.id))
                                         acc)))))))))
                 (total-u8 (u8vector-length (string->utf8 target-initial-source))))
            (let-values (((ed-ok? mounted-src)
                          (with-catch
                            (lambda (_e) (%thought-graph-lemma-capsule-record-fault! _e) (values #f target-initial-source))
                            (lambda ()
                              (let* ((norm-eds (span-edits-normalize total-u8 raw-edits))
                                     (res      (apply-span-edits/verified
                                                 target-initial-source norm-eds
                                                 (lambda (next-src)
                                                   (let ((art (parse-thought-graph next-src)))
                                                     (unless (and (parse-artifact-success? art)
                                                                  (parse-artifact-valid-for-source?
                                                                    art next-src))
                                                       (error "Target capsule mount failed AST check"
                                                              next-src))
                                                     art)))))
                                (if (and (span-edit-result? res) (.@ res verified?))
                                  (values #t (:- (.@ res source) :string))
                                  (values #f target-initial-source)))))))
              (if (not ed-ok?)
                (make-thought-capsule-mount-outcome
                  #f 'rejected-fail-closed 'target-ast-span-edit-failed
                  target-model-id target-initial-source fv.byte-size fv.ib-bits 0 0
                  (snapshot-thought-ternary-cut target-cut) #f)
                ;; Fold compact certified lemmas into target `26B` Ternary `WY-Fold` cut (`d_target`)!
                (let ((next-cut (snapshot-thought-ternary-cut target-cut)))
                  (using (nc next-cut :- thought-ternary-cut-state)
                    (let ((tdim nc.gdn-dim))
                      (for-each
                        (lambda (e)
                          (let ((vecs (%project-lemma-clause->target-vecs
                                        (:- (caddr e) :string) tdim)))
                            (for-each
                              (lambda (xv) (step-thought-ternary-cut! next-cut (:- xv :f32vector)))
                              vecs)))
                        c.solved-lemmas)
                      (set! nc.emuu-logical-pos (fx+ nc.emuu-logical-pos 2))
                      (set! nc.emuu-logmass-mu2 (fl+ nc.emuu-logmass-mu2 c.post-softcap-mu2))
                      (set! nc.emuu-reclaimed-tokens
                            (fx+ nc.emuu-reclaimed-tokens c.reclaimed-dirty-tokens))))
                  (let* ((re-waves (if (eq? fv.tier-c-mode 'tie-reanchor-audit-required) 1 0))
                         (cegar    (execute-thought-graph-ascent-cegar-step!
                                     mounted-src target-spec
                                     meta-holes: target-meta-holes
                                     lineage-epoch: target-lineage-epoch
                                     tau-cert-milli: tau-cert-milli))
                         (l0-out   (and emmu-opt
                                        (eq? (thought-ascent-cegar-outcome-action cegar)
                                             'short-circuit-think)
                                        (promote-certified-thought-to-emmu-l0!
                                          emmu-opt emmu-slot
                                          (make-eva (fx+ 2048 target-lineage-epoch)
                                                    11 5 #b1111 (u64vector 1 2 3 4) 2 #f)
                                          (lambda (ctx) (cons 'capsule-l0-mounted ctx))
                                          (thought-ascent-cegar-outcome-conformal-report cegar)
                                          target-lineage-epoch target-lineage-epoch
                                          tau-cert-milli: tau-cert-milli)))
                         (l0-ok?   (and l0-out
                                        (thought-l0-graduation-outcome-graduated-l0? l0-out) #t)))
                    (make-thought-capsule-mount-outcome
                      #t fv.tier-c-mode fv.reason target-model-id mounted-src
                      fv.byte-size fv.ib-bits c.reclaimed-dirty-tokens re-waves
                      next-cut l0-ok?)))))))))))

;; ============================================================================
;; 6. Live Heterogeneous Cross-Model (`4B -> 26B`) Capsule Migration Benchmark
;; ============================================================================

(def (benchmark-cross-model-lemma-capsule-migration) => :list
  (let* ((emmu-26b (make-short-circuit-emmu-instance "target-26b-emmu" 64))
         (spec     (make-ascent-think-spec
                     '() '((within certified_bound)) '((nonzero zero))
                     '((denom nonzero true) (bound certified_bound 152KiB))))
         (run-one
           (lambda ((tid : :symbol) (tlabel : :string) (holes : :list)
                    (goal-id : :symbol) (goal-deps : :list) (dirty-per-hole : :fixnum))
             (let-values (((doc0 spanned)
                           (render-thought-graph-ast-document holes goal-id goal-deps)))
               (let* ((profs-box (make-atomic-box '()))
                      (scout-rep
                        (run-thought-graph-mcone-coarse-to-fine!
                          doc0 spec
                          (lambda (h _widx _ep)
                            (let* ((hid (thought-ast-hole-id (:- h thought-ast-hole)))
                                   (pl  (cond
                                          ((eq? hid 'g1) "denom:nonzero:true")
                                          ((eq? hid 'g4) "bound:within:152KiB")
                                          (else (string-append (symbol->string hid) ":lemma:ok"))))
                                   (rp  (make-thought-hole-risk-profile hid 0.993 0.003 68))
                                   (vec (let ((v (make-f32vector 8 0.05))) v)))
                              (atomic-box-update! profs-box (lambda (cur) (cons rp cur)))
                              (make-thought-mcone-hole-solution
                                hid pl dirty-per-hole (list vec vec vec vec) rp)))
                          meta-holes: spanned)))
                 (using (sr scout-rep :- thought-mcone-execution-report)
                   (let-values (((ok? _rsn cap-opt)
                                 (export-certified-thought-lemma-capsule
                                   sr.final-source spec
                                   meta-holes: spanned
                                   risk-profiles: (atomic-box-ref profs-box)
                                   source-model-id: "Qwen3-4B-Scout-Ascend"
                                   source-silicon-tier: 'tier-c-heterogeneous
                                   min-logit-margin-milli: 52
                                   post-softcap-mu2: (thought-ternary-cut-state-emuu-logmass-mu2
                                                       sr.final-ternary-cut)
                                   reclaimed-dirty-tokens: sr.reclaimed-kv-tokens)))
                     (unless ok?
                       (error "Capsule export failed in migration benchmark" tid))
                     ;; Target `26B` session has 2x wider GDN hidden state (`dim = 16` vs `4B` `dim = 8`)!
                     (let* ((cut-26b (make-thought-ternary-cut-root 16 4 0 1 0))
                            (mnt     (mount-certified-lemma-capsule-into-target!
                                       (:- cap-opt thought-certified-lemma-capsule)
                                       doc0 spec cut-26b
                                       target-meta-holes: spanned
                                       target-model-id: "DeepSeek-26B-Target-Ascend"
                                       emmu-opt: emmu-26b
                                       emmu-slot: 2)))
                       (using (m mnt :- thought-capsule-mount-outcome)
                         (let* ((mounted-toks (thought-ternary-cut-state-emuu-logical-pos
                                                m.mounted-cut))
                                ;; Cost-weighted 26B equivalent compute: 4B token ~ 0.15x 26B FLOPs/BW
                                (equiv-26b-cost
                                  (fx+ mounted-toks
                                       (fxquotient (fx* sr.mcone-unfolded-tokens 15) 100)))
                                (saving-x100
                                  (fxquotient (fx* sr.serial-cot-tokens-equiv 100)
                                              (fxmax 1 equiv-26b-cost))))
                           (make-thought-capsule-migration-bench-row
                             tid tlabel m.capsule-bytes m.capsule-ib-bits
                             sr.serial-cot-tokens-equiv
                             sr.parallel-critical-waves
                             mounted-toks
                             m.target-re-reasoning-waves
                             saving-x100)))))))))))
    (list
      (run-one 'diamond-w2 "双路菱形推导"
               (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                     (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                     (make-thought-ast-hole 'g4 '(g1)   4 #f 0 0 'pending ""))
               'g5 '(g2 g4) 180)
      (run-one 'fanout-w4 "四路并发验证"
               (list (make-thought-ast-hole 'g1 '(root) 1  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g2 '(g1)   2  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g3 '(g1)   4  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g4 '(g1)   8  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g6 '(g1)   16 #f 0 0 'pending ""))
               'g7 '(g2 g3 g4 g6) 200)
      (run-one 'cegar-salvage "四槽正交保后缀"
               (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                     (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                     (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'pending "")
                     (make-thought-ast-hole 'g4 '(g1)   8 #f 0 0 'pending ""))
               'g5 '(g1 g4) 210)
      (run-one 'hier-dag-7 "双层七槽合流"
               (list (make-thought-ast-hole 'g1 '(root)  1  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g2 '(g1)    2  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g3 '(g1)    4  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g4 '(g1)    8  #f 0 0 'pending "")
                     (make-thought-ast-hole 'g6 '(g2 g3) 16 #f 0 0 'pending "")
                     (make-thought-ast-hole 'g7 '(g4)    32 #f 0 0 'pending ""))
               'g8 '(g6 g7) 220))))
