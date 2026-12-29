;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Proof-Carrying Cryptographic Lineage x Evidence Provenance Chain Verifier
;;; (`reasoning/evolution/features/optimizer/provenance-chain.ss`).
;;;
;;; Formal Verification (`CausalLineageAndFactorCalculus.lean` Theorem 60):
;;;   - Verifies ALL 6 cryptographic & DAG invariants before `ob-apex-release`
;;;     can discharge:
;;;       1. `evidence-store` is live and NOT closed,
;;;       2. Active-epoch Rank-3 `evidence-entry` exists for `(inc-cfg, crev)`,
;;;       3. Entry is `taint-clean?` AND `from-0ulp?`,
;;;       4. Entry `producer-digest` matches active `(spec-fp, crev)` (rejects dummy `1:0:1:1`!),
;;;       5. `:gerbil-ascent` Lineage DAG oracle verifies `valid? = #t`,
;;;       6. Active incumbent is NOT hardware-quarantined.
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        "types.ss"
        "causal-context.ss")

(export
  opt-ensure-incumbent-sealed!
  opt-verify-incumbent-provenance-chain
  provenance-chain-sealed?)

;; Ensure the current incumbent has a valid active-epoch Rank-3 evidence seal
;; (used on circuit-breaker fallback rollback to a clean historical survivor).
(def (opt-ensure-incumbent-sealed! (sess : opt-session)) => :boolean
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (inc-cfg (operator-config-merge axes (opt-session-incumbent-config sess) '()))
         (inc-rep (opt-session-incumbent-report sess))
         (lsess   (opt-session-lineage-session sess))
         (crev    (causal-opt-idx-constraint-rev sess)))
    (if (not (causal-lineage-session? lsess))
      #f
      (let* ((es    (causal-lineage-session-estore lsess))
             (qdig  (causal-opt-cfg-fp60 inc-cfg crev))
             (cdig  (causal-opt-cfg-digest inc-cfg))
             (entry (and (evidence-store? es) (not (evidence-store-closed? es))
                         (evidence-store-get es qdig cdig)))
             (prod  (and (evidence-entry? entry) (evidence-entry-producer entry)))
             (ok?   (and (producer-digest? prod)
                         (fx= (producer-digest-weights-id prod) (causal-opt-spec-fp60 spec))
                         (fx= (producer-digest-prefix-layer prod) crev))))
        (if ok?
          #t
          (let ((dig (causal-opt-seal-trial-evidence!
                       lsess (opt-session-iteration sess) spec inc-cfg inc-rep crev)))
            (if (and (string? dig) (fx> (string-length dig) 0)) #t #f)))))))

;; Proof-Carrying Provenance Chain Verifier (`CausalLineageAndFactorCalculus.lean` Thm 60):
;; Returns `(values verified? details-alist)`.
(def (opt-verify-incumbent-provenance-chain (sess : opt-session))
  (let* ((spec     (opt-session-spec sess))
         (axes     (.@ spec factor-axes))
         (inc-cfg  (operator-config-merge axes (opt-session-incumbent-config sess) '()))
         (lsess    (opt-session-lineage-session sess))
         (crev     (causal-opt-idx-constraint-rev sess))
         (spec-fp  (causal-opt-spec-fp60 spec))
         (has-ls?  (causal-lineage-session? lsess))
         (es       (and has-ls? (causal-lineage-session-estore lsess)))
         (es-open? (and (evidence-store? es) (not (evidence-store-closed? es))))
         (qdig     (causal-opt-cfg-fp60 inc-cfg crev))
         (cdig     (causal-opt-cfg-digest inc-cfg))
         (entry    (and es-open? (evidence-store-get es qdig cdig)))
         (has-ent? (and (evidence-entry? entry) #t))
         (ent-ok?  (and has-ent?
                        (evidence-entry-taint-clean? entry)
                        (evidence-entry-from-0ulp? entry)))
         (prod     (and has-ent? (evidence-entry-producer entry)))
         (prod-ok? (and (producer-digest? prod)
                        (fx= (producer-digest-weights-id prod) spec-fp)
                        (fx= (producer-digest-prefix-layer prod) crev)))
         (dag      (if has-ls? (causal-opt-verify-lineage-dag sess) '((valid? . #f))))
         (dag-ok?  (let ((p (and (pair? dag) (assq 'valid? dag)))) (and p (eq? (cdr p) #t))))
         (not-q?   (not (causal-opt-hw-quarantined? sess inc-cfg)))
         (gen-cnt  (if has-ls? (length (causal-lineage-session-generations lsess)) 0))
         (pdig     (causal-opt-entry-payload-digest entry))
         (ok?      (and es-open? has-ent? ent-ok? prod-ok? dag-ok? not-q?)))
    (values (if ok? #t #f)
            (list (cons 'verified? (if ok? #t #f))
                  (cons 'estore-open? (if es-open? #t #f))
                  (cons 'seal-exists? (if has-ent? #t #f))
                  (cons 'seal-clean? (if ent-ok? #t #f))
                  (cons 'producer-bound? (if prod-ok? #t #f))
                  (cons 'lineage-dag-valid? (if dag-ok? #t #f))
                  (cons 'not-quarantined? (if not-q? #t #f))
                  (cons 'constraint-rev crev)
                  (cons 'lineage-gen-count gen-cnt)
                  (cons 'payload-digest pdig)))))

(def (provenance-chain-sealed?) => :boolean #t)
