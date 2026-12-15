;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-poo-lazy-causal-cut
;;;
;;; Constitutional Law 10 — Pure Native POO (`:clan/poo/object`) C4 Precedence
;;; Linearization & Scale-Free Lazy Uncompressed Causal-Cut Resolver
;;; (`epistemic-poo-lazy-causal-cut.ss`).
;;;
;;; Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;; ZERO `:gerbil/runtime/c3` low-level bypasses, `GLOBAL_SCC = 0`, ZERO `eval`,
;;; ZERO hardcoded domain rules).
;;;
;;; Uses `:clan/poo/object` `.o` / `.mix` / `=> (lambda (sup) ...)` NATIVELY so:
;;;   1. POO's built-in C4 prototype engine linearizes arbitrary causal Org/GQL DAGs
;;;      (`Nodup` diamond reconvergence, `Theorem LC-1a`),
;;;   2. Reversing the POO C4 Precedence List produces exact causal mount order
;;;      (`premise < dependent`, `Theorem LC-1b`),
;;;   3. `:SUPERSEDES:` / higher-precedence overrides propagate through POO C4
;;;      inheritance to shadow obsolete drafts at `0` GPU `EMUU-KV` tokens while
;;;      keeping them 100% verbatim in `.org` SSOT (`Theorem LC-1c`),
;;;   4. Every node's `lazy-materialized-slab` slot is a native POO lazy thunk:
;;;      for a `1M / 10M+` logical token corpus, ONLY nodes inside the minimal
;;;      active causal cut are ever instantiated as POO prototypes or evaluated
;;;      (`O(|CausalCut|)` GPU KV bound, `0` lossy summary, `Theorems LC-2a..2c`)!
;;;
;;; Formal Proofs:
;;;   - Lean 4: `C4LazyCausalCutAndAntiChatterAdmissionSafety.lean`
;;;     (Theorems `LC-1a..1c`, `LC-2a..2c`, `[RED-NEG-LC-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsC4LazyCausalCutAdmissionSpec.lean` (7/7 PASS).

(import (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss"
        "epistemic-graph-query-engine.ss"
        "epistemic-gql-org-translator.ss"
        "epistemic-gql-org-symbiotic.ss"
        "epistemic-memory-belief-revision.ss")

(export
  (struct-out poo-c4-lazy-cut-plan)
  PooCausalRoot.
  PooC4LazyCausalCutResolver.
  resolve-poo-c4-lazy-cut  resolve-poo-c4-lazy-cut$clos-generic
  epistemic-poo-c4-resolve-lazy-cut
  epistemic-poo-c4-demand-node-slab!
  epistemic-poo-c4-verify-mount-order)

;; Native POO root prototype for causal DAG linearization & shadowing (`Theorem LC-1`).
(.def PooCausalRoot.
  node-id:        "__poo-causal-root__"
  causal-lineage: '()
  shadowed-ids:   '()
  active-facts:   '())

(defstruct poo-c4-lazy-cut-plan
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (calibration-receipt     : :t)       ;; `symbiotic-query-calibration-receipt`
   (focal-ids               : :list)
   (c4-precedence-list      : :list)    ;; Most-specific -> root (`Nodup`, POO C4 native!)
   (shadowed-ids            : :list)    ;; Obsolete `:SUPERSEDES:`-dominated IDs (`0` GPU KV!)
   (mount-order-ids         : :list)    ;; `reverse(c4-precedence-list) \ shadowed` (premise -> dependent!)
   (causal-edges-in-cut     : :list)    ;; list of `(premise-id . dependent-id)` verified in mount order
   (logical-total-nodes     : :fixnum)
   (logical-total-bytes     : :fixnum)
   (logical-est-tokens      : :fixnum)
   (active-cut-nodes        : :fixnum)
   (active-cut-bytes        : :fixnum)
   (active-cut-est-tokens   : :fixnum)
   (skipped-logical-pct     : :flonum)
   (summary-loss-tokens     : :fixnum)  ;; ALWAYS `0` (100% verbatim uncompressed cut!)
   (query-proto             : :t)       ;; live POO prototype (`(.@ query-proto causal-lineage)`)
   (proto-by-id             : :t))      ;; hash-table `section-id -> POO lazy node prototype`
  transparent: #t
  final: #t)

(.def PooC4LazyCausalCutResolver.
  feature-name:          'law10-poo-native-c4-lazy-uncompressed-causal-cut
  implementation-name:   'clan-poo-dot-mix-c4-precedence-and-lazy-slot-thunks
  uses-native-poo-c4?:   #t
  zero-lossy-summary?:   #t
  scale-free-lazy-kv?:   #t)

(.defgeneric resolve-poo-c4-lazy-cut
  (resolver idx ctx raw-query max-hops lateral-rels materialize-fn))

(def (%dedup-keep-first (xs : :list)) => :list
  (let ((seen (make-hash-table))
        (out  '()))
    (for-each
      (lambda (x)
        (unless (hash-key? seen x)
          (hash-put! seen x #t)
          (set! out (cons x out))))
      xs)
    (reverse out)))

(def (%est-tokens-from-bytes (b : :fixnum)) => :fixnum
  (if (fx<= b 0) 0 (fxmax 1 (fxquotient (fx+ b 3) 4))))

(def (%collect-visible-stratum0-anchors
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let ((ranks (hash-ref ix.by-stratum 0 '()))
          (out   '()))
      (for-each
        (lambda (rk)
          (let ((nd (vector-ref ix.nodes-vec rk)))
            (when (epistemic-mvcc-node-visible? nd ctx)
              (set! out (cons (epistemic-org-node-id nd) out)))))
        ranks)
      (reverse out))))

;; Discover the exact backward causal parents & lateral witnesses for `uid` using
;; `OrgGraphSearchIndex.` CSR adjacency (`O(deg(u))` — NEVER scans the 1M-token corpus!).
;; Returns `(values parent-ids shadowed-target-ids causal-pairs)`:
;;   - `parent-ids`: ordered list of premise IDs that MUST precede `uid` in mount order
;;     (Org tree parent + incoming causal edges `p -> u` + incoming `:CONTRADICTS:`/`:SUPERSEDES:`
;;     witnesses that dominate or modify `uid`!).
;;   - `shadowed-target-ids`: obsolete IDs directly dominated by `uid` via `:SUPERSEDES:`
;;     (or higher-authority `:CONTRADICTS:` when `auth(u) > auth(v)`!).
(def (%node-causal-parents-and-shadows
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (uid : :string)
       (allowed-rels : :list))
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((rk   (hash-ref ix.id->rank uid #f))
           (nd   (and rk (vector-ref ix.nodes-vec rk)))
           (nvec ix.nodes-vec))
      (if (not nd)
        (values '() '() '())
        (using (u nd :- epistemic-org-node)
          (let ((parents '())
                (shadows '())
                (pairs   '())
                (pseen   (make-hash-table)))
            (def (add-parent! pid)
              (when (and (string? pid)
                         (not (string=? pid uid))
                         (not (hash-key? pseen pid)))
                (let ((prk (hash-ref ix.id->rank pid #f)))
                  (when prk
                    (let ((pnd (vector-ref nvec prk)))
                      (when (epistemic-mvcc-node-visible? pnd ctx)
                        (hash-put! pseen pid #t)
                        (set! parents (cons pid parents))
                        (set! pairs (cons (cons pid uid) pairs))))))))
            ;; 1. Incoming causal premises `p --rel--> u` (via O(deg_in) hash-adjacency!)
            (for-each
              (lambda (ed)
                (let* ((rel (epistemic-lateral-edge-rel ed))
                       (pid (epistemic-lateral-edge-src-id ed)))
                  (when (and (memq rel allowed-rels)
                             (epistemic-mvcc-edge-visible? ed ctx))
                    ;; If `p` strictly defeats/contradicts `u`, `p` is an overriding challenger, not a premise of `u`;
                    ;; for causal dependencies (`after`, `depends-on`, `mitigates`, `causes`, `supports`, `babel-*`), `p` precedes `u`!
                    (unless (memq rel +MEMORY-DEFEAT-RELS+)
                      (add-parent! pid)))))
              (hash-ref ix.in-adj uid '()))
            ;; 2. Outgoing Law 10/11 defeat edges emitted by `u`:
            ;;    Delegates strictly to `epistemic-memory-admits-direct-defeat?` (Rule 8 SSOT!
            ;;    Theorems `LC-1c`, `ME-1a..1c`): admitted targets are SHADOWED (`0` GPU KV tokens!).
            (for-each
              (lambda (ed)
                (let* ((rel (epistemic-lateral-edge-rel ed))
                       (vid (epistemic-lateral-edge-dst-id ed)))
                  (when (and (memq rel allowed-rels)
                             (memq rel +MEMORY-DEFEAT-RELS+)
                             (epistemic-mvcc-edge-visible? ed ctx))
                    (let* ((vrk (hash-ref ix.id->rank vid #f))
                           (vnd (and vrk (vector-ref nvec vrk))))
                      (when (and vnd (epistemic-mvcc-node-visible? vnd ctx))
                        (if (epistemic-memory-admits-direct-defeat? u vnd rel)
                          (set! shadows (cons vid shadows))
                          (when (eq? rel 'contradicts)
                            (add-parent! vid))))))))
              (hash-ref ix.out-adj uid '()))
            ;; 3. Org hierarchy parent (stratum-0/1 section lineage) as general fallback base
            (when (string? u.parent-id)
              (add-parent! u.parent-id))
            (values (reverse parents) (%dedup-keep-first shadows) (reverse pairs))))))))

;; Pull any higher-authority visible defeat challengers (`resolves`, `rectifies`,
;; `invalidates`, `supersedes`, `contradicts`) targeting a focal node `fid` — OR
;; targeting an upstream premise/bug of a retired focal workaround — into the query's
;; focal frontier so corrections & upstream fixes are NEVER missed even when querying
;; the older error, bug, or retired workaround ID!
(def (%expand-focal-overrides
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (focal-ids : :list)
       (allowed-rels : :list)
       (rev : memory-revision-receipt)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let ((seen   (make-hash-table))
          (out    '())
          (ret-ht (let ((t (make-hash-table)))
                    (for-each (lambda (id) (hash-put! t id #t))
                              (memory-revision-receipt-all-retired-ids rev))
                    t))
          (rsn-ht (memory-revision-receipt-defeat-reasons-ht rev)))
      (def (push! id)
        (when (and (string? id)
                   (not (hash-key? ret-ht id))
                   (not (hash-key? seen id)))
          (hash-put! seen id #t)
          (set! out (cons id out))))
      (def (pull-challengers! tid depth)
        (let ((ent (hash-ref rsn-ht tid #f)))
          (when (and (pair? ent) (string? (cdr ent)) (not (string=? (cdr ent) "dred-lfp")))
            (push! (cdr ent))))
        (for-each
          (lambda (ed)
            (let* ((rel (epistemic-lateral-edge-rel ed))
                   (sid (epistemic-lateral-edge-src-id ed)))
              (when (and (memq rel allowed-rels)
                         (epistemic-mvcc-edge-visible? ed ctx))
                (let* ((srk (hash-ref ix.id->rank sid #f))
                       (snd (and srk (vector-ref ix.nodes-vec srk))))
                  (when (and snd (epistemic-mvcc-node-visible? snd ctx))
                    (cond
                      ((memq rel +MEMORY-DEFEAT-RELS+)
                       (let* ((trk (hash-ref ix.id->rank tid #f))
                              (tnd (and trk (vector-ref ix.nodes-vec trk))))
                         (when (and tnd (epistemic-memory-admits-direct-defeat? snd tnd rel))
                           (push! sid))))
                      ;; If `tid` was transitively retired via `DRed`, walk upstream support
                      ;; (`mitigates`/`depends-on`/`after`) to pull the verified fix that retired it!
                      ((and (fx> depth 0)
                            (hash-key? ret-ht tid)
                            (memq rel '(mitigates depends-on after)))
                       (pull-challengers! sid (fx- depth 1)))))))))
          (hash-ref ix.in-adj tid '())))
      ;; Put overriding challengers / verified fixes FIRST (leftmost in POO `.mix` = highest C4 precedence!)
      (for-each (lambda (fid) (pull-challengers! fid 4)) focal-ids)
      (for-each push! focal-ids)
      (reverse out))))

;; Verify `Theorem LC-1b`: every causal edge `(premise . dependent)` whose endpoints
;; both appear in `mount-order` satisfies `pos(premise) < pos(dependent)`.
(def (epistemic-poo-c4-verify-mount-order (mount-order : :list) (causal-pairs : :list)) => :boolean
  (let ((pos-ht (make-hash-table)))
    (let lp ((xs mount-order) (i 0))
      (when (pair? xs)
        (hash-put! pos-ht (car xs) i)
        (lp (cdr xs) (fx+ i 1))))
    (let chk ((es causal-pairs))
      (if (null? es)
        #t
        (let* ((e  (car es))
               (p0 (hash-ref pos-ht (car e) #f))
               (p1 (hash-ref pos-ht (cdr e) #f)))
          (if (and p0 p1 (not (fx< p0 p1)))
            #f
            (chk (cdr es))))))))

;; Lazily demand and memoize ONE node's uncompressed `EMUU-KV` slab via POO native lazy slot!
(def (epistemic-poo-c4-demand-node-slab! (plan : poo-c4-lazy-cut-plan) (section-id : :string))
  (let ((proto (hash-ref (poo-c4-lazy-cut-plan-proto-by-id plan) section-id #f)))
    (if proto
      (.@ proto lazy-materialized-slab)
      #f)))

(without-observation
  (lambda ()
    (.defmethod (resolve-poo-c4-lazy-cut
                  (resolver (prototype PooC4LazyCausalCutResolver.))
                  idx ctx raw-query max-hops lateral-rels materialize-fn)
      (using (ix idx :- epistemic-org-graph-index)
        (let* ((crec (symbiotic-machine-calibrate-query raw-query ix ctx))
               (tot-n ix.node-count)
               (tot-b (let ((s 0))
                        (do ((i 0 (fx+ i 1))) ((fx>= i tot-n))
                          (set! s (fx+ s (epistemic-org-node-raw-bytes (vector-ref ix.nodes-vec i)))))
                        s))
               (tot-t (%est-tokens-from-bytes tot-b)))
          (if (not (symbiotic-query-calibration-receipt-admitted? crec))
            (make-poo-c4-lazy-cut-plan
              #f (symbiotic-query-calibration-receipt-reason crec) crec
              '() '() '() '() '() tot-n tot-b tot-t 0 0 0 100.0 0 #f (make-hash-table))
            (let* ((rev      (epistemic-memory-compute-dred-revision ix ctx))
                   (ret-ids  (memory-revision-receipt-all-retired-ids rev))
                   (ret-ht   (let ((t (make-hash-table)))
                               (for-each (lambda (id) (hash-put! t id #t)) ret-ids)
                               t))
                   (raw-foc  (symbiotic-query-calibration-receipt-matched-ids crec))
                   (eff-foc  (%expand-focal-overrides ix ctx raw-foc lateral-rels rev))
                   (anc-ids  (filter (lambda (aid) (not (hash-key? ret-ht aid)))
                                     (%collect-visible-stratum0-anchors ix ctx)))
                   (proto-ht (make-hash-table))
                   (visiting (make-hash-table))
                   (all-pairs '())
                   (cycle?   #f))
              ;; Lazily construct native `:clan/poo/object` prototypes ONLY for the tiny
              ;; grounded backward causal light-cone `S_cone` (`O(|S_cone|)` — NEVER touches
              ;; non-cut or Law 11 `DRed`-retired stale nodes!).
              (def (build-node-proto! uid depth)
                (or (hash-ref proto-ht uid #f)
                    (if (hash-key? ret-ht uid)
                      PooCausalRoot.
                      (if (hash-key? visiting uid)
                        (begin (set! cycle? #t) PooCausalRoot.)
                        (let* ((rk (hash-ref ix.id->rank uid #f))
                               (nd (and rk (vector-ref ix.nodes-vec rk))))
                          (if (not nd)
                            PooCausalRoot.
                            (begin
                              (hash-put! visiting uid #t)
                              (let-values (((pids sids epairs)
                                            (if (fx< depth max-hops)
                                              (%node-causal-parents-and-shadows ix ctx uid lateral-rels)
                                              (values '() '() '()))))
                                (let ((live-pids (filter (lambda (p) (not (hash-key? ret-ht p))) pids)))
                                  (set! all-pairs (append epairs all-pairs))
                                  (let* ((pprotos (if (null? live-pids)
                                                    (list PooCausalRoot.)
                                                    (map (lambda (pid) (build-node-proto! pid (fx+ depth 1))) live-pids)))
                                         (rb      (epistemic-org-node-raw-bytes nd))
                                         (own     (.o node-id:        uid
                                                      stratum:        (epistemic-org-node-stratum nd)
                                                      authority:      (epistemic-org-node-authority nd)
                                                      raw-bytes:      rb
                                                      est-tokens:     (%est-tokens-from-bytes rb)
                                                      ;; POO native C4 Precedence List chaining (`Theorem LC-1a`)
                                                      causal-lineage: => (lambda (sup) (cons uid sup))
                                                      ;; POO native C4 shadowing union (`Theorem LC-1c`)
                                                      shadowed-ids:   => (lambda (sup) (append sids sup))
                                                      ;; POO native lazy thunk (`Theorem LC-2a`): ONLY runs on demand!
                                                      lazy-materialized-slab:
                                                        (if (procedure? materialize-fn)
                                                          (materialize-fn uid nd)
                                                          (list 'lazy-slab uid rb))))
                                         (composed (apply .mix own pprotos)))
                                    (hash-remove! visiting uid)
                                    (hash-put! proto-ht uid composed)
                                    composed))))))))))
              (let* ((foc-protos (map (lambda (fid) (build-node-proto! fid 0)) eff-foc))
                     (anc-protos (map (lambda (aid) (build-node-proto! aid max-hops)) anc-ids))
                     (roots      (append foc-protos anc-protos))
                     (q-proto    (if (null? roots)
                                   PooCausalRoot.
                                   (apply .mix (append roots (list PooCausalRoot.))))))
                (if cycle?
                  (make-poo-c4-lazy-cut-plan
                    #f 'causal-cycle-detected-in-c4-cone crec
                    raw-foc '() ret-ids '() '() tot-n tot-b tot-t 0 0 0 100.0 0 q-proto proto-ht)
                  (let* ((raw-pl   (%dedup-keep-first (.@ q-proto causal-lineage)))
                         ;; Union POO C4 direct shadows with Law 11 Well-Founded `DRed` retired IDs
                         ;; (`Theorem ME-3b`: ZERO defeated/stale/zombie memories enter GPU `EMUU-KV`!)
                         (shad-ids (%dedup-keep-first (append (.@ q-proto shadowed-ids) ret-ids)))
                         (shad-ht  (let ((t (make-hash-table)))
                                     (for-each (lambda (id) (hash-put! t id #t)) shad-ids)
                                     t))
                         ;; Theorem LC-1b: reverse POO C4 Precedence List -> premise precedes dependent!
                         ;; Theorem LC-1c: strip shadowed obsolete drafts (`0` GPU KV tokens!).
                         (mnt-ord  (filter (lambda (id) (not (hash-key? shad-ht id))) (reverse raw-pl)))
                         (ord-ok?  (epistemic-poo-c4-verify-mount-order mnt-ord all-pairs))
                         (cut-b    (let ((s 0))
                                     (for-each
                                       (lambda (id)
                                         (let ((rk (hash-ref ix.id->rank id #f)))
                                           (when rk
                                             (set! s (fx+ s (epistemic-org-node-raw-bytes (vector-ref ix.nodes-vec rk)))))))
                                       mnt-ord)
                                     s))
                         (cut-t    (%est-tokens-from-bytes cut-b))
                         (skip-pct (if (fx> tot-b 0)
                                     (fl* 100.0 (fl/ (exact->inexact (fxmax 0 (fx- tot-b cut-b)))
                                                     (exact->inexact tot-b)))
                                     0.0)))
                    (if (not ord-ok?)
                      (make-poo-c4-lazy-cut-plan
                        #f 'c4-mount-order-violation crec
                        raw-foc raw-pl shad-ids mnt-ord all-pairs
                        tot-n tot-b tot-t (length mnt-ord) cut-b cut-t skip-pct 0 q-proto proto-ht)
                      (make-poo-c4-lazy-cut-plan
                        #t 'poo-c4-lazy-causal-cut-admitted crec
                        raw-foc raw-pl shad-ids mnt-ord all-pairs
                        tot-n tot-b tot-t (length mnt-ord) cut-b cut-t skip-pct 0 q-proto proto-ht))))))))))))

(def (epistemic-poo-c4-resolve-lazy-cut
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       raw-query
       max-hops:       (max-hops : :fixnum := 4)
       lateral-rels:   (lateral-rels : :list := +MEMORY-ALL-LATERAL-RELS+)
       materialize-fn: (materialize-fn #f)
       resolver:       (resolver PooC4LazyCausalCutResolver.)) => poo-c4-lazy-cut-plan
  (resolve-poo-c4-lazy-cut resolver idx ctx raw-query max-hops lateral-rels materialize-fn))
