;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Hardware Constraint Revision (`opt-session-revise-constraint!`) &
;;; Physics-Coupled Saddle-Escape 2-Factor Frontier (`Reasoning.Evolution`).
;;;
;;; Formal Verification:
;;;   `dev/proofs/lean/Reasoning/ConstraintRevisionAndSaddleEscapeSafety.lean`
;;;     - Thm 1-2: Saddle-escape 2-factor moves pair conditioned cliff taboos
;;;       with distinct enabling axes (memory-caching / fusion / occupancy /
;;;       pipeline-sync), staying strictly distinct from Pillar-3 immortal
;;;       exact-config bans while jumping across coupled hardware cliffs in 1 step.
;;;     - Thm 3: Live hardware constraint tightening inserts a Rank-3
;;;       `'invalidates` node (`OPT:CONSTRAINT:<rev>`) into Pillar-1
;;;       `epistemic-org-graph-index`, defeating violating incumbents and
;;;       transitively retracting stale conditioned taboos via Kleene LFP DReD
;;;       while preserving all historical Rank-3 `Evidence` seals and Lineage DAG.
;;;     - Thm 4: Revising `L_1` within `OpA`'s `doc-key` preserves shared `L_0`
;;;       and sibling `OpB` Host-RAM `"EMKV2"` slabs while triggering surgical
;;;       `dred_inv > 0` eviction of stale pre-revision `OpA` slabs.
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `kernel/*`, ZERO `runtime/*`,
;;; ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .slot? .ref)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        "types.ss"
        "causal-context.ss")

(export
  causal-opt-constraint-rev
  causal-opt-constraint-label
  opt-session-revise-constraint!
  causal-optimizer-saddle-escape-moves)

(def +cr-vt-open-end+ 999999999)

(def (%cr-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%cr-make-node (id : :string) (parent-id : :t) (subtree-id : :string)
                    (title : :string) (tags : :list) (props : :list)
                    (vt : :fixnum) (facts : :list)) => epistemic-org-node
  (make-epistemic-org-node
    id parent-id subtree-id 2 1 title
    tags props '() '() '() #t
    +EPISTEMIC-MODE-COMMITTED+ 0
    vt +cr-vt-open-end+ vt
    3 "opt-evolution"
    (fxmax 64 (string-length title)) 32 16
    facts))

(def (%cr-make-edge (src : :string) (dst : :string) (rel : :symbol) (vt : :fixnum))
  => epistemic-lateral-edge
  (make-epistemic-lateral-edge
    src dst rel +EPISTEMIC-MODE-COMMITTED+ 0 vt +cr-vt-open-end+ vt))

(def (%cr-node-prop (node : epistemic-org-node) (key : :string) (default : :string := "")) => :string
  (let lp ((ps (epistemic-org-node-props-alist node)))
    (cond ((null? ps) default)
          ((and (pair? (car ps)) (string=? (caar ps) key)) (cdar ps))
          (else (lp (cdr ps))))))

(def (causal-opt-constraint-rev (sess : opt-session)) => :fixnum
  (let ((idx (opt-session-causal-index sess)))
    (if (epistemic-org-graph-index? idx)
      (length (epistemic-index-sexpr-select-node-ids
                idx '(tag "opt_constraint")
                (causal-opt-mvcc-ctx (opt-session-iteration sess))))
      0)))

(def (causal-opt-constraint-label (sess : opt-session)) => :string
  (let ((idx (opt-session-causal-index sess)))
    (if (not (epistemic-org-graph-index? idx))
      "initial"
      (let ((cids (epistemic-index-sexpr-select-node-ids
                    idx '(tag "opt_constraint")
                    (causal-opt-mvcc-ctx (opt-session-iteration sess)))))
        (if (null? cids)
          "initial"
          (let* ((last-id (car (reverse cids)))
                 (rk      (hash-get (epistemic-org-graph-index-id->rank idx) last-id))
                 (nd      (and (fixnum? rk)
                               (vector-ref (epistemic-org-graph-index-nodes-vec idx) rk))))
            (if (epistemic-org-node? nd)
              (%cr-node-prop nd "CONSTRAINT_LABEL" last-id)
              last-id)))))))

(def (%cr-tail-admissible? (rep : OperatorEvalReport) spec) => :boolean
  (let ((max-jr (and spec (.slot? spec 'max-tail-jitter-ratio)
                     (.@ spec max-tail-jitter-ratio))))
    (if (not (and (real? max-jr) (fl> (exact->inexact max-jr) 1.0)))
      #t
      (let* ((p50  (exact->inexact (OperatorEvalReport-latency-us rep)))
             (t-in (exact->inexact (OperatorEvalReport-tail-latency-us rep)))
             (p99  (if (fl> t-in 0.0) (flmax p50 t-in) p50))
             (jr   (if (fl> p50 1e-6) (fl/ p99 p50) 1.0)))
        (fl<= jr (exact->inexact max-jr))))))

;; Joint Four-Bound Contract Admissibility (RD + Tail-Jitter + ResourceEnvelope,
;; `MultiEpochAndQuarantineSafety.lean` Thm 49 & `TransferAndEnvelopeSafety.lean` Thm 57).
(def (%cr-report-admissible? (rep : OperatorEvalReport) (spec : :t := #f)) => :boolean
  (operator-report-spec-admissible? rep spec))

(def (%cr-seal-evidence! (lsess : causal-lineage-session)
                         (iter : :fixnum) (rev : :fixnum) (spec-id : :string)
                         spec (cfg : :list) (rep : OperatorEvalReport)) => :void
  (let* ((es    (causal-lineage-session-estore lsess))
         (qdig  (causal-opt-cfg-fp60 cfg rev))
         (prod  (make-producer-digest 1 0 1 1))
         (clean? (and (OperatorEvalReport-compile-ok? rep)
                      (OperatorEvalReport-audit-ok? rep)
                      (OperatorEvalReport-parity-ok? rep)
                      (fx= (OperatorEvalReport-nan-inf-count rep) 0)))
         (adm?  (%cr-report-admissible? rep spec)))
    (evidence-store-seal!
      es qdig prod iter iter (list spec-id) clean? clean? #t 1
      (list (cons 'iteration iter) (cons 'constraint-rev rev)
            (cons 'cfg cfg) (cons 'lat-us (OperatorEvalReport-latency-us rep))
            (cons 'passed clean?) (cons 'admissible adm?))
      (causal-opt-cfg-digest cfg))
    (void)))

;; Mid-Evolution Live Hardware Constraint Revision (`Lean Theorem 3 & 4`):
;;   1. Re-evaluates baseline & historical configs under `new-spec`.
;;   2. Appends Rank-3 `OPT:CONSTRAINT:<rev>` node with `'invalidates` edges to
;;      the old incumbent (and defeats violating incumbents in Kleene LFP DReD,
;;      transitively retracting stale conditioned taboos!).
;;   3. Promotes the fastest STILL-ADMISSIBLE historical config (or falls back
;;      to `new-spec` baseline), seals a new Rank-3 Evidence receipt, and
;;      updates `opt-session` so the next turn preserves immutable `L_0` while
;;      revising `L_1` (`:CONSTRAINT_REV: <rev>` -> surgical `dred_inv > 0`!).
(def (opt-session-revise-constraint!
       (sess : opt-session)
       new-spec
       constraint-label: (label : :string := "hardware-constraint-revised"))
  (let* ((axes      (.@ new-spec factor-axes))
         (base-cfg  (operator-config-merge axes (.@ new-spec baseline-config) '()))
         (base-rep  (evaluate-operator-candidate new-spec base-cfg))
         (old-inc   (opt-session-incumbent-config sess))
         (old-id    (opt-session-incumbent-node-id sess))
         (iter      (fx+ (opt-session-iteration sess) 1))
         (next-rev  (fx+ (causal-opt-constraint-rev sess) 1))
         (spec-id   (causal-opt-spec-node-id new-spec))
         (cid       (string-append "OPT:CONSTRAINT:" (number->string next-rev)))
         (lsess     (opt-session-lineage-session sess))
         (idx       (opt-session-causal-index sess))
         ;; Re-evaluate old incumbent & historical configs under `new-spec`.
         ;; Hardware-persistent runtime quarantines survive ALL contract revisions
         ;; (Lean Thm 46); purely contract-scoped RD configs unlock on relaxation!
         (old-hwq?  (causal-opt-hw-quarantined? sess old-inc))
         (old-reval (evaluate-operator-candidate new-spec old-inc))
         (old-ok?   (and (not old-hwq?) (%cr-report-admissible? old-reval new-spec)))
         (best-cfg  (if old-ok? old-inc base-cfg))
         (best-rep  (if old-ok? old-reval base-rep))
         (bad-revs  (if (or old-ok? old-hwq?) '() (list (cons old-inc old-reval))))
         (hwq-cfgs  (if old-hwq? (list old-inc) '()))
         ;; Synchronized Epoch-`next-rev` ledger of re-evaluated reports under `new-spec` (Thm 59):
         ;; eliminates stale Epoch-`e` passing ghosts from Pareto, Silicon-Law harvest & factor-cone!
         (reeval-rev (if (equal? old-inc base-cfg) (list base-rep) (list old-reval base-rep)))
         (adm-revs   (append (if (%cr-report-admissible? base-rep new-spec) (list (cons base-cfg base-rep)) '())
                             (if (and old-ok? (not (equal? old-inc base-cfg))) (list (cons old-inc old-reval)) '())))
         (seen-cfgs (make-hash-table)))
    (hash-put! seen-cfgs (%cr-sexpr->str base-cfg) #t)
    (hash-put! seen-cfgs (%cr-sexpr->str old-inc) #t)
    ;; Recover fastest non-hardware-quarantined historical schedule admissible under `new-spec`
    (for-each
      (lambda (hrep)
        (let* ((hcfg (operator-config-merge axes (OperatorEvalReport-config-alist hrep) '()))
               (hk   (%cr-sexpr->str hcfg)))
          (unless (hash-key? seen-cfgs hk)
            (hash-put! seen-cfgs hk #t)
            (let ((r (evaluate-operator-candidate new-spec hcfg)))
              (set! reeval-rev (cons r reeval-rev))
              (if (causal-opt-hw-quarantined? sess hcfg)
                (set! hwq-cfgs (cons hcfg hwq-cfgs))
                (if (%cr-report-admissible? r new-spec)
                  (begin
                    (set! adm-revs (cons (cons hcfg r) adm-revs))
                    (when (or (not (%cr-report-admissible? best-rep new-spec))
                              (fl< (OperatorEvalReport-latency-us r)
                                   (OperatorEvalReport-latency-us best-rep)))
                      (set! best-cfg hcfg)
                      (set! best-rep r)))
                  (set! bad-revs (cons (cons hcfg r) bad-revs))))))))
      (opt-session-eval-reports-rev sess))
    ;; Seal Rank-3 Evidence under `next-rev` for ALL admissible re-evaluated configs & incumbent (Thm 59)
    (for-each (lambda (pr) (%cr-seal-evidence! lsess iter next-rev spec-id new-spec (car pr) (cdr pr)))
              adm-revs)
    (%cr-seal-evidence! lsess iter next-rev spec-id new-spec best-cfg best-rep)
    (causal-lineage-step-and-seal! lsess 0 iter #f)
    (causal-lineage-ban-fingerprint! lsess (causal-opt-cfg-fp60 base-cfg next-rev) "revised-baseline")
    (causal-lineage-ban-fingerprint! lsess (causal-opt-cfg-fp60 best-cfg next-rev) "revised-incumbent")
    (let* ((new-inc-id (causal-opt-incumbent-node-id iter))
           (cfg-dig    (causal-opt-cfg-digest best-cfg))
           (n-con      (%cr-make-node
                         cid spec-id spec-id
                         (string-append "Constraint Revision " (number->string next-rev) ": " label)
                         '("opt_constraint")
                         (list (cons "ID" cid)
                               (cons "EMUU_STRATUM" "1")
                               (cons "CONSTRAINT_REV" (number->string next-rev))
                               (cons "CONSTRAINT_LABEL" label)
                               (cons "OLD_INCUMBENT_ADMITTED" (if old-ok? "true" "false"))
                               (cons "WITNESS_DIGEST" cfg-dig))
                         iter
                         (list (list 'constraint-rev next-rev label))))
           ;; `cid --invalidates--> old-id` & `prev-cid` defeats old incumbent & old constraint epoch,
           ;; retracting stale conditioned & previous-epoch RD taboos via Kleene LFP DReD (Lean Thm 31)!
           (prev-cid   (string-append "OPT:CONSTRAINT:" (number->string (fx- next-rev 1))))
           (con-edges  (append (list (%cr-make-edge spec-id cid 'depends-on iter)
                                     (%cr-make-edge cid old-id 'invalidates iter))
                               (if (hash-key? (epistemic-org-graph-index-id->rank idx) prev-cid)
                                 (list (%cr-make-edge cid prev-cid 'invalidates iter))
                                 '())))
           (idx1       (epistemic-index-append-node! idx n-con con-edges))
           (n-inc      (%cr-make-node
                         new-inc-id spec-id spec-id
                         (string-append "Incumbent " (number->string iter) " (rev=" (number->string next-rev) ")")
                         '("opt_incumbent")
                         (list (cons "ID" new-inc-id)
                               (cons "EMUU_STRATUM" "1")
                               (cons "CONSTRAINT_REV" (number->string next-rev))
                               (cons "CFG_DIGEST" cfg-dig)
                               (cons "CFG_SEXPR" (%cr-sexpr->str best-cfg))
                               (cons "SUPERSEDES" old-id)
                               (cons "WITNESS_DIGEST" cfg-dig))
                         iter
                         (list (list 'incumbent 'cfg best-cfg)
                               (list 'incumbent 'constraint-rev next-rev))))
           (idx2       (epistemic-index-append-node!
                         idx1 n-inc
                         (list (%cr-make-edge cid new-inc-id 'depends-on iter)
                               (%cr-make-edge new-inc-id old-id 'supersedes iter))))
           (cax        (if (.slot? new-spec 'coding-axis-name) (.ref new-spec 'coding-axis-name) #f))
           (idx3       idx2)
           (tried-ht   (make-hash-table))
           (tht        (opt-session-taboo-ht sess)))
      (hash-put! tried-ht (%cr-sexpr->str base-cfg) #t)
      (hash-put! tried-ht (%cr-sexpr->str best-cfg) #t)
      (for-each (lambda (qcfg) (hash-put! tried-ht (%cr-sexpr->str qcfg) #t)) hwq-cfgs)
      (hash-clear! tht)
      ;; Preserve proven negative witnesses from re-evaluation under tightened `new-spec`:
      ;; ban each newly inadmissible config under `next-rev`, and record a Pillar-1
      ;; `opt_taboo` node attached to `cid` for coding values breaching Rate-Distortion parity!
      (for-each
        (lambda (pr)
          (let ((bcfg (car pr)) (brep (cdr pr)))
            (hash-put! tried-ht (%cr-sexpr->str bcfg) #t)
            (causal-lineage-ban-fingerprint!
              lsess (causal-opt-cfg-fp60 bcfg next-rev) "constraint-revision-inadmissible")
            (when (and cax (not (OperatorEvalReport-parity-ok? brep)))
              (let ((cv (operator-config-ref bcfg cax #f)))
                (when cv
                  (let* ((tkey (causal-opt-taboo-key cax cv))
                         (tid  (causal-opt-taboo-node-id cax cv cid)))
                    (hash-put! tht tkey 'rate-distortion-violation)
                    (unless (hash-key? (epistemic-org-graph-index-id->rank idx3) tid)
                      (set! idx3
                            (epistemic-index-append-node!
                              idx3
                              (%cr-make-node
                                tid spec-id spec-id
                                (string-append "Taboo " tkey " |" cid " (rate-distortion-violation)")
                                '("opt_taboo")
                                (list (cons "ID" tid)
                                      (cons "EMUU_STRATUM" "1")
                                      (cons "CONDITION_INCUMBENT" cid)
                                      (cons "TABOO_KEY" tkey)
                                      (cons "TABOO_AXIS" (symbol->string cax))
                                      (cons "TABOO_VAL" (%cr-sexpr->str cv))
                                      (cons "REASON" "rate-distortion-violation")
                                      (cons "WITNESS_DIGEST" (causal-opt-cfg-digest bcfg)))
                                iter
                                (list (list 'taboo cax cv cid)))
                              (list (%cr-make-edge cid tid 'depends-on iter)))))))))))
        bad-revs)
      (let ((dred (epistemic-memory-compute-dred-revision idx3 (causal-opt-mvcc-ctx iter))))
        (set! (opt-session-spec sess) new-spec)
        (set! (opt-session-baseline-report sess) base-rep)
        (set! (opt-session-incumbent-report sess) best-rep)
        (set! (opt-session-incumbent-config sess) best-cfg)
        (set! (opt-session-eval-reports-rev sess)
              (cons best-rep
                    (let lp ((xs reeval-rev) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((r (car xs)))
                          (if (equal? (operator-config-merge axes (OperatorEvalReport-config-alist r) '()) best-cfg)
                            (lp (cdr xs) acc)
                            (lp (cdr xs) (cons r acc))))))))
        (set! (opt-session-iteration sess) iter)
        (set! (opt-session-tried-configs-ht sess) tried-ht)
        (set! (opt-session-causal-index sess) idx3)
        (set! (opt-session-dred-receipt sess) dred)
        (set! (opt-session-incumbent-node-id sess) new-inc-id)
        ;; Refresh L_1 Spec while keeping Stratum-0 L_0 Domain Anchor bit-identical!
        (set! (opt-session-stratum0-anchor-text sess) #f)
        (set! (opt-session-turn-transcript-rev sess) '())
        (list (cons 'constraint-rev next-rev)
              (cons 'constraint-label label)
              (cons 'old-incumbent-id old-id)
              (cons 'old-incumbent-admitted? old-ok?)
              (cons 'new-incumbent-id new-inc-id)
              (cons 'new-incumbent-config best-cfg)
              (cons 'new-incumbent-lat-us (OperatorEvalReport-latency-us best-rep))
              (cons 'retracted-incumbents (causal-opt-retracted-incumbents sess))
              (cons 'retracted-taboos (causal-opt-retracted-taboos sess)))))))

;; -------------------------------------------------------------------------
;; Physics-Coupled Saddle-Escape 2-Factor Frontier (Lean Theorems 1 & 2)
;; -------------------------------------------------------------------------

(def +cr-enabler-kinds+ '(memory-caching fusion occupancy pipeline-sync))

(def (%cr-high-leverage-val (sess : opt-session) (ax : OperatorFactorAxis) (inc-cfg : :list))
  (let* ((nm  (OperatorFactorAxis-name ax))
         (cur (operator-config-ref inc-cfg nm #f))
         (rev-dom (reverse (OperatorFactorAxis-domain ax))))
    (let lp ((vs rev-dom))
      (cond ((null? vs) #f)
            ((or (equal? (car vs) cur)
                 (causal-opt-axis-taboo? sess nm (car vs)))
             (lp (cdr vs)))
            (else (car vs))))))

;; Explicit Cliff-Escape 2-Factor Moves (Lean Theorems 1 & 2):
;; Pairs any active conditioned taboo `(ax_t, v_t)` with a distinct non-taboo
;; enabling axis `(ax_e, v_e)` (`kind in '(memory-caching fusion occupancy pipeline-sync)`),
;; guaranteed strictly distinct from the immortally banned cliff config!
(def (causal-optimizer-saddle-escape-moves
       (sess : opt-session)
       max-moves: (max-moves : :fixnum := 4)) => :list
  (let* ((spec     (opt-session-spec sess))
         (axes     (.@ spec factor-axes))
         (inc-cfg  (opt-session-incumbent-config sess))
         (seen-cfg (make-hash-table))
         (out      '())
         (cnt      0))
    (for-each
      (lambda (ax-t)
        (let ((nt (OperatorFactorAxis-name ax-t)))
          (for-each
            (lambda (vt)
              (when (and (fx< cnt max-moves) (causal-opt-axis-taboo? sess nt vt))
                (for-each
                  (lambda (ax-e)
                    (let ((ne (OperatorFactorAxis-name ax-e)))
                      (when (and (fx< cnt max-moves)
                                 (not (eq? ne nt))
                                 (memq (OperatorFactorAxis-kind ax-e) +cr-enabler-kinds+))
                        (let ((ve (%cr-high-leverage-val sess ax-e inc-cfg)))
                          (when ve
                            (let* ((ovs      (list (cons ne ve) (cons nt vt)))
                                   (cand-cfg (operator-config-merge axes inc-cfg ovs))
                                   (ckey     (%cr-sexpr->str cand-cfg)))
                              (unless (or (hash-key? seen-cfg ckey)
                                          (causal-opt-config-tried? sess cand-cfg))
                                (hash-put! seen-cfg ckey #t)
                                (set! cnt (fx+ cnt 1))
                                (set! out (cons (make-causal-frontier-move
                                                  (string-append "SE" (number->string cnt))
                                                  ovs cand-cfg 1.25 'saddle-escape-pair)
                                                out)))))))))
                  axes)))
            (OperatorFactorAxis-domain ax-t))))
      axes)
    (reverse out)))
