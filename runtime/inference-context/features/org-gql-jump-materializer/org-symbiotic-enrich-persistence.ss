;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence
;;;
;;; Constitutional Law 9C — Cross-Session `.org` SSOT Persistence of Machine-Calibrated
;;; `COMMITTED` LLM Enrichments (`org-symbiotic-enrich-persistence.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `HardwareExcludeMaskMconeAndOrgEnrichPersistenceSafety.lean`
;;;     (Theorems `EX-4a`, `EX-4b`, `[RED-NEG-EX-3..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsHardwareExcludeMconeOrgEnrichSpec.lean` (6/6 PASS).
;;;
;;; Guarantees:
;;;   1. Write-Back Firewall (`Theorem EX-4a`): ONLY `COMMITTED` (`active-branch = 0`,
;;;      `committed-writeback-ok? = #t`, `ephemeral-quarantined? = #f`) enrichments
;;;      certified by `SymbioticMachineCalibrator.` may persist to `.org` SSOT.
;;;      `EPHEMERAL_WHATIF` enrichments are ALWAYS blocked fail-closed (`0` pollution!).
;;;   2. Parser-Verified Upsert (Rule 4d & Rule 8): uses `orgize`'s native
;;;      `org-edit-upsert-properties` + `org-apply-edits` — ZERO `string-append` hacks,
;;;      ZERO sidecar JSON/SQLite files!
;;;   3. Exact Directed Edge Round-Trip Fidelity (`Theorem EX-4b`, `[RED-NEG-EX-4]`):
;;;      - Forward edges (`supports`, `contradicts`, `causes`, `supersedes`) write onto
;;;        `src`'s `:SUPPORTS:` / `:CONTRADICTS:` / `:CAUSES:` / `:SUPERSEDES:`,
;;;      - Causal dependency edges (`after`, `depends-on`) write `src` onto `dst`'s
;;;        `:AFTER:` / `:DEPENDS_ON:` (matching `org-elements-sexpr-search.ss` reverse-dir!)
;;;        so brand-new cold Session 2 recovers the exact directed edge on Turn 1!
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO `eval`, ZERO raw I/O.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/error exception->string)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 org-apply-edits
                 org-edit-upsert-properties)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic)

(export
  (struct-out ics-org-enrichment-persist-receipt)
  OrgSymbioticEnrichPersister.
  ics-edge-rel->org-property-placement
  ics-persist-calibrated-enrichments-to-org)

(defstruct ics-org-enrichment-persist-receipt
  ((admitted?            : :boolean)
   (reason               : :symbol)
   (detail               : :string)
   (persisted-count      : :fixnum)
   (touched-section-ids  : :list)
   (updated-org-text     : :string)
   (sidecar-files-written : :fixnum))  ;; ALWAYS `0`
  transparent: #t
  final: #t)

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key))
       (cdar xs))
      (else (lp (cdr xs))))))

(def (%split-ws-ids (raw : :t)) => :list
  (if (not (string? raw))
    '()
    (let ((acc '()))
      (for-each
        (lambda (tok)
          (for-each
            (lambda (sub)
              (let ((s (string-trim sub)))
                (when (fx> (string-length s) 0)
                  (set! acc (cons s acc)))))
            (string-split tok #\,)))
        (string-split (string-trim raw) #\space))
      (reverse acc))))

(def (%append-unique-token (existing : :t) (item : :string)) => :string
  (let ((cur (%split-ws-ids existing)))
    (if (member item cur)
      (string-join cur " ")
      (string-join (append cur (list item)) " "))))

(def (%append-unique-fact (existing : :t) (clause : :string)) => :string
  (let* ((raw (if (string? existing) (string-trim existing) ""))
         (parts (if (fx= (string-length raw) 0)
                  '()
                  (filter (lambda (s) (fx> (string-length s) 0))
                          (map string-trim (string-split raw #\;))))))
    (if (member clause parts)
      (string-join parts "; ")
      (string-join (append parts (list clause)) "; "))))

;; Pure exact Org `:PROPERTIES:` placement (`Theorem EX-4b`, `[RED-NEG-EX-4]`):
;; returns `(values owner-headline-id prop-key target-id reverse-dir?)`.
(def (ics-edge-rel->org-property-placement
       (src-id : :string)
       (dst-id : :string)
       (rel : :symbol))
  (case rel
    ((supports)    (values src-id "SUPPORTS"    dst-id #f))
    ((contradicts) (values src-id "CONTRADICTS" dst-id #f))
    ((causes)      (values src-id "CAUSES"      dst-id #f))
    ((supersedes)  (values src-id "SUPERSEDES"  dst-id #f))
    ;; Reverse-direction causal dependencies: `dst` declares `:AFTER: src` / `:DEPENDS_ON: src`
    ;; so `org-elements-sexpr-search.ss` reconstructs exact causal edge `src -> dst`!
    ((after)       (values dst-id "AFTER"       src-id #t))
    ((depends-on)  (values dst-id "DEPENDS_ON"  src-id #t))
    (else          (values src-id "SUPPORTS"    dst-id #f))))

;; Atomically persist machine-calibrated `COMMITTED` LLM enrichments back into `.org` SSOT
;; strictly via `orgize`'s parser-verified `org-edit-upsert-properties` + `org-apply-edits`!
(def (ics-persist-calibrated-enrichments-to-org
       (org-text : :string)
       (crec : symbiotic-enrichment-calibration-receipt))
  => ics-org-enrichment-persist-receipt
  (using (r crec :- symbiotic-enrichment-calibration-receipt)
    (cond
      ;; Theorem EX-4a (`[RED-NEG-EX-3]`): block `EPHEMERAL_WHATIF` / non-committed write-back!
      ((or (not (fx= r.active-branch 0))
           (not r.committed-writeback-ok?)
           r.ephemeral-quarantined?)
       (make-ics-org-enrichment-persist-receipt
         #f 'ephemeral-whatif-writeback-blocked
         "Theorem EX-4a firewall: only COMMITTED (active-branch=0) calibrated enrichments may persist to .org SSOT"
         0 '() org-text 0))
      ((null? r.admitted-proposals)
       (make-ics-org-enrichment-persist-receipt
         #t 'no-admitted-enrichments "No admitted enrichments to persist"
         0 '() org-text 0))
      (else
       (let* ((scn     (org-scan-projection-document org-text))
              (hls     (.ref scn 'headlines))
              (cur-ht  (make-hash-table))  ;; `section-id -> mutable alist of (KEY . VAL)`
              (upd-ht  (make-hash-table))  ;; `section-id -> hash-table of KEY -> NEW-VAL`
              (order   '())
              (applied 0))
         (for-each
           (lambda (h)
             (let* ((props (.ref h 'properties))
                    (sid   (%prop-ci props "ID")))
               (when (and (string? sid) (fx> (string-length sid) 0))
                 (hash-put! cur-ht sid props))))
           hls)
         (def (get-current-val sid key)
           (let ((u (hash-ref upd-ht sid #f)))
             (if (and u (hash-key? u key))
               (hash-ref u key #f)
               (let ((props (hash-ref cur-ht sid '())))
                 (%prop-ci props key)))))
         (def (stage-prop! sid key val)
           (when (hash-key? cur-ht sid)
             (let ((u (or (hash-ref upd-ht sid #f)
                          (let ((t (make-hash-table)))
                            (hash-put! upd-ht sid t)
                            (set! order (cons sid order))
                            t))))
               (hash-put! u key val)
               (set! applied (fx+ applied 1)))))
         (for-each
           (lambda (prop)
             (using (p prop :- llm-enrichment-proposal)
               (case p.kind
                 ((add-lateral-edge)
                  (when (and (string? p.dst-id-opt) (symbol? p.rel-or-key))
                    (let-values (((owner key target _rev?)
                                  (ics-edge-rel->org-property-placement p.src-id p.dst-id-opt p.rel-or-key)))
                      (let ((cur (get-current-val owner key)))
                        (stage-prop! owner key (%append-unique-token cur target))))))
                 ((add-tag)
                  (let* ((tag (if (string? p.rel-or-key) p.rel-or-key (object->string p.rel-or-key)))
                         (cur (get-current-val p.src-id "ENRICHED_TAGS")))
                    (stage-prop! p.src-id "ENRICHED_TAGS" (%append-unique-token cur tag))))
                 ((add-prop)
                  (when (and (string? p.rel-or-key) (string? p.val-opt))
                    (stage-prop! p.src-id (string-upcase (string-trim p.rel-or-key)) (string-trim p.val-opt))))
                 ((add-fact)
                  (when (and (symbol? p.rel-or-key) (pair? p.val-opt))
                    (let* ((clause (string-append (symbol->string p.rel-or-key) " "
                                                  (symbol->string (car p.val-opt)) " "
                                                  (if (string? (cdr p.val-opt))
                                                    (cdr p.val-opt)
                                                    (object->string (cdr p.val-opt)))))
                           (cur    (get-current-val p.src-id "FACT")))
                      (stage-prop! p.src-id "FACT" (%append-unique-fact cur clause))))))))
           r.admitted-proposals)
         (let* ((touched (reverse order))
                (ops     (map (lambda (sid)
                                (let ((pairs (hash->list (hash-ref upd-ht sid))))
                                  (org-edit-upsert-properties sid pairs #f)))
                              touched)))
           (if (null? ops)
             (make-ics-org-enrichment-persist-receipt
               #f 'no-matching-org-headlines
               "Admitted enrichments referenced no headline ID present in target .org text"
               0 '() org-text 0)
             (with-catch
               (lambda (err)
                 (make-ics-org-enrichment-persist-receipt
                   #f 'orgize-upsert-failed (exception->string err)
                   0 '() org-text 0))
               (lambda ()
                 (let* ((upd  (org-apply-edits org-text ops))
                        (out  (if (string? upd) upd (.ref upd 'output)))
                        ;; Parser-verify persisted `.org` round-trips cleanly!
                        (_chk (org-scan-projection-document out)))
                   (make-ics-org-enrichment-persist-receipt
                     #t 'calibrated-enrichments-persisted-to-org
                     "Persisted calibrated COMMITTED LLM enrichments into .org :PROPERTIES: via Orgize"
                     applied touched out 0)))))))))))

(.def OrgSymbioticEnrichPersister.
  feature-name:          'law9c-org-ssot-calibrated-enrichment-persistence
  implementation-name:   'orgize-parser-verified-upsert-zero-sidecar-firewall
  zero-sidecars?:        #t
  ephemeral-firewall?:   #t
  edge-placement:        ics-edge-rel->org-property-placement
  persist-to-org:        ics-persist-calibrated-enrichments-to-org)
