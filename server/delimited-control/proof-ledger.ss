;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 55 (`REQ-IDWR-52`): Formal Proof-Carrying Merkle DAG Ledger built on
;;; Gerbil Scheme's `:std/algorithm/{graph,scc,witness}` (`CompactGraph` CSR,
;;; iterative Tarjan `SccPartition`, transitive `scc-merkle-digests`, persistent
;;; `WitnessTree`, and exact `compact-graph-dirty-cone` invalidation).
;;;   - `timeline-merkle-audit`: maps the entire multi-branch session DAG + merge
;;;     edges into a `CompactGraph`, proves strict acyclicity via `compact-graph-scc`,
;;;     computes O(V+E) transitive Merkle digests via `scc-merkle-digests`, seals
;;;     them in a persistent `WitnessTree`, and verifies every FNV-1a proof cut.
;;;   - `ProofOracleCache.` + `wrap-verifier-with-proof-cache`: thread-safe
;;;     content-addressed formal proof cache keyed by exact proof obligation
;;;     `(oracle-tag, min-ple, slot, tokens, ple-lookups, nan-inf)` so repeated
;;;     formal SysML+CBMC proofs hit cache with zero redundant OS subprocesses.
;;;   - `timeline-rollback-to-verified!`: fail-closed rollback of the active branch
;;;     to its latest FNV-1a-verified proof-carrying cut, using
;;;     `compact-graph-dirty-cone` to compute the exact invalidated dirty cone.

(import (only-in :clan/poo/object .def .o .@)
        :std/algorithm/graph
        :std/algorithm/scc
        :std/algorithm/witness
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/delimited-control/session-timeline)

(export
  idwr-proof-merkle-dag-admitted?
  ProofOracleCache.
  make-proof-oracle-cache
  proof-cache-stats
  wrap-verifier-with-proof-cache
  timeline-merkle-audit
  timeline-witness-diff
  timeline-rollback-to-verified!)

(def (idwr-proof-merkle-dag-admitted? scc-acyclic merkle-valid verified-cuts
                                      cache-hits dirty-dropped rollback-cert-ok
                                      max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-proof-merkle-dag-admitted
         scc-acyclic merkle-valid verified-cuts cache-hits dirty-dropped
         rollback-cert-ok max-ab coord-gpu nan)))

(def (%fnv1a-str s)
  (let ((n (string-length s)))
    (let lp ((i 0) (h #x811C9DC5))
      (if (>= i n)
        h
        (let* ((b  (bitwise-and (char->integer (string-ref s i)) #xFF))
               (h2 (bitwise-and (* (bitwise-xor h b) #x01000193) #xFFFFFFFF)))
          (lp (+ i 1) h2))))))

(def (%fnv1a-mix a b)
  (let* ((sa (if (integer? a) (number->string a) (if (string? a) a "0")))
         (sb (if (integer? b) (number->string b) (if (string? b) b "0"))))
    (%fnv1a-str (string-append sa "|" sb))))

(def (%node-key bname turn-idx)
  (string-append bname ":" (number->string turn-idx)))

(def (%entry-self-digest key entry)
  (let* ((slot  (cdr (assq 'slot entry)))
         (mid   (cdr (assq 'model-id entry)))
         (cur   (cdr (assq 'cursor-tok entry)))
         (toks  (cdr (assq 'tokens entry)))
         (ple   (cdr (assq 'ple-lookups entry)))
         (seal  (cdr (assq 'seal entry)))
         (cert  (timeline-entry-proof-cert entry))
         (valid (if (timeline-entry-seal-valid? entry) "1" "0")))
    (%fnv1a-str
      (string-append key "|" (number->string slot) "|" mid "|"
                     (number->string cur) "|" (number->string toks) "|"
                     (number->string ple) "|" (number->string seal) "|"
                     cert "|" valid))))

(def (%build-session-compact-graph dag)
  ;; Builds a deterministic CSR `CompactGraph` (`u -> dep`) over ALL turns across
  ;; ALL branches in `dag`, including sequential parent edges, branch fork edges,
  ;; and cross-branch merge provenance edges.
  (let* ((bs       (cdr (assq 'branches dag)))
         (node-tbl (make-hash-table))
         (adj-tbl  (make-hash-table))
         (seal-tbl (make-hash-table))
         (keys-rev '())
         (all-ok   #t))
    ;; Pass 1: register all branch turns chronologically (oldest -> newest)
    (for-each
      (lambda (kv)
        (let* ((bname (car kv))
               (brec  (cdr kv))
               (ents  (reverse (cdr (assq 'entries brec)))))
          (for-each
            (lambda (e)
              (let* ((tidx (cdr (assq 'turn-idx e)))
                     (k    (%node-key bname tidx))
                     (sl   (cdr (assq 'seal e))))
                (unless (timeline-entry-seal-valid? e)
                  (set! all-ok #f))
                (hash-put! node-tbl k e)
                (hash-put! seal-tbl (cons bname sl) k)
                (set! keys-rev (cons k keys-rev))))
            ents)))
      bs)
    ;; Pass 2: build dependency adjacency list (`u -> deps`)
    (for-each
      (lambda (kv)
        (let* ((bname  (car kv))
               (brec   (cdr kv))
               (parent (cdr (assq 'parent brec)))
               (fturn  (cdr (assq 'fork-turn brec)))
               (ents   (reverse (cdr (assq 'entries brec)))))
          (let lp ((xs ents) (prev-k #f))
            (when (pair? xs)
              (let* ((e    (car xs))
                     (tidx (cdr (assq 'turn-idx e)))
                     (k    (%node-key bname tidx))
                     (deps '()))
                (when prev-k
                  (set! deps (cons prev-k deps)))
                (when (and (string? parent) (> (string-length parent) 0)
                           (> fturn 0) (= tidx (+ fturn 1)))
                  (let ((pk (%node-key parent fturn)))
                    (when (hash-key? node-tbl pk)
                      (set! deps (cons pk deps)))))
                (let ((mp-b (assq 'merge-parent-branch e))
                      (mp-s (assq 'merge-parent-seal e)))
                  (when (and mp-b mp-s (string? (cdr mp-b)) (integer? (cdr mp-s)))
                    (let ((mk (hash-get seal-tbl (cons (cdr mp-b) (cdr mp-s)))))
                      (when (and mk (not (equal? mk k)))
                        (set! deps (cons mk deps))))))
                (hash-put! adj-tbl k deps)
                (lp (cdr xs) k))))))
      bs)
    (let* ((keys (reverse keys-rev))
           (g    (make-compact-graph keys (lambda (k) (or (hash-get adj-tbl k) '()))))
           (n    (compact-graph-node-count g))
           (self-vec (make-vector n 0)))
      (let lp ((ord 0))
        (when (< ord n)
          (let* ((k (compact-graph-key g ord))
                 (e (hash-get node-tbl k)))
            (vector-set! self-vec ord (%entry-self-digest k e)))
          (lp (+ ord 1))))
      (values g node-tbl self-vec all-ok))))

(def (%combine-scc-fnv1a member-pairs child-digests)
  (let ((acc #x811C9DC5))
    (for-each
      (lambda (mp)
        (set! acc (%fnv1a-mix acc (car mp)))
        (set! acc (%fnv1a-mix acc (cdr mp))))
      member-pairs)
    (for-each
      (lambda (cd)
        (set! acc (%fnv1a-mix acc cd)))
      child-digests)
    acc))

(def (timeline-merkle-audit store session-id)
  ;; Full-DAG formal audit powered by `:std/algorithm/{graph,scc,witness}`.
  (let ((dag (timeline-dag-snapshot store session-id)))
    (if (not dag)
      #f
      (let-values (((g node-tbl self-vec all-ok) (%build-session-compact-graph dag)))
        (let* ((n       (compact-graph-node-count g))
               (e-cnt   (compact-graph-edge-count g))
               (part    (compact-graph-scc g))
               (acyc?   (scc-partition-acyclic? part))
               (fast?   (compact-graph-acyclic-fast? g))
               (mvec    (scc-merkle-digests part self-vec %combine-scc-fnv1a))
               (leaf-v  (make-vector n 0)))
          (let lp ((ord 0))
            (when (< ord n)
              (vector-set! leaf-v ord (scc-node-merkle-digest part mvec ord))
              (lp (+ ord 1))))
          (let* ((wt      (make-witness-tree leaf-v combine: %fnv1a-mix))
                 (root-d  (or (witness-tree-root-digest wt) 0))
                 (act     (cdr (assq 'active-branch dag)))
                 (bs      (cdr (assq 'branches dag)))
                 (ab-kv   (assoc act bs))
                 (aents   (if ab-kv (cdr (assq 'entries (cdr ab-kv))) '()))
                 (ahead   (and (pair? aents) (car aents)))
                 (hkey    (and ahead (%node-key act (cdr (assq 'turn-idx ahead)))))
                 (hord    (and hkey (compact-graph-ordinal g hkey #f)))
                 (head-m  (if hord (scc-node-merkle-digest part mvec hord) 0))
                 (v-cnt   0)
                 (lv-turn 0)
                 (ledger
                   (map (lambda (e)
                          (let* ((tidx (cdr (assq 'turn-idx e)))
                                 (cert (timeline-entry-proof-cert e))
                                 (ok?  (timeline-entry-seal-valid? e))
                                 (v?   (and ok? (> (string-length cert) 0)))
                                 (k    (%node-key act tidx))
                                 (ord  (compact-graph-ordinal g k #f))
                                 (md   (if ord (scc-node-merkle-digest part mvec ord) 0)))
                            (when v?
                              (set! v-cnt (+ v-cnt 1))
                              (when (> tidx lv-turn) (set! lv-turn tidx)))
                            `((turn-idx      . ,tidx)
                              (model-id      . ,(cdr (assq 'model-id e)))
                              (seal          . ,(cdr (assq 'seal e)))
                              (proof-cert    . ,cert)
                              (merkle-digest . ,md)
                              (verified      . ,v?))))
                        (reverse aents))))
            `((session-id           . ,session-id)
              (active-branch        . ,act)
              (branch-count         . ,(length bs))
              (node-count           . ,n)
              (edge-count           . ,e-cnt)
              (scc-count            . ,(scc-partition-count part))
              (scc-acyclic          . ,acyc?)
              (acyclic-fast         . ,fast?)
              (all-seals-valid      . ,all-ok)
              (chain-valid          . ,(and acyc? all-ok))
              (dag-merkle-root      . ,root-d)
              (active-head-merkle   . ,head-m)
              (active-turns         . ,(length aents))
              (verified-cuts        . ,v-cnt)
              (latest-verified-turn . ,lv-turn)
              (latest-proof-cert    . ,(if ahead (timeline-entry-proof-cert ahead) ""))
              (witness-tree         . ,wt)
              (compact-graph        . ,g)
              (turn-ledger          . ,ledger))))))))

(def (timeline-witness-diff audit-a audit-b)
  ;; O(k log N) exact leaf diff across two compatible `WitnessTree` snapshots.
  (let ((wta (and (pair? audit-a) (cdr (assq 'witness-tree audit-a))))
        (wtb (and (pair? audit-b) (cdr (assq 'witness-tree audit-b)))))
    (if (and (WitnessTree? wta) (WitnessTree? wtb)
             (= (witness-tree-size wta) (witness-tree-size wtb)))
      (witness-tree-diff wta wtb)
      #f)))

(def (timeline-rollback-to-verified! store session-id)
  ;; Fail-closed dirty-cone rollback on the active branch:
  ;;   1. Verifies the current DAG via `CompactGraph` + `compact-graph-scc`.
  ;;   2. Finds the latest FNV-1a-verified proof-carrying cut on the active branch.
  ;;   3. Uses `compact-graph-dirty-cone` on the unverified speculative turns above
  ;;      that cut to compute the exact transitive dirty cone dropped.
  ;;   4. Atomically slices the active branch back to the verified cut and returns
  ;;      the freshly audited Merkle root and preserved proof certificate.
  (let ((dag (timeline-dag-snapshot store session-id)))
    (if (not dag)
      #f
      (let-values (((g _nt _sv all-ok) (%build-session-compact-graph dag)))
        (let* ((part  (compact-graph-scc g))
               (act   (cdr (assq 'active-branch dag)))
               (bs    (cdr (assq 'branches dag)))
               (ab-kv (assoc act bs))
               (aents (if ab-kv (cdr (assq 'entries (cdr ab-kv))) '())))
          (if (or (not all-ok) (not (scc-partition-acyclic? part)) (null? aents))
            #f
            ;; Locate latest verified proof-carrying cut on active branch (aents is newest-first)
            (let lp ((xs aents) (dropped-rev '()))
              (cond
               ((null? xs) #f) ;; fail-closed: zero verified cuts exist!
               ((and (timeline-entry-seal-valid? (car xs))
                     (> (string-length (timeline-entry-proof-cert (car xs))) 0))
                (let* ((kept       xs)
                       (target-e   (car kept))
                       (tgt-turn   (cdr (assq 'turn-idx target-e)))
                       (tgt-cur    (cdr (assq 'cursor-tok target-e)))
                       (tgt-cert   (timeline-entry-proof-cert target-e))
                       (seed-keys  (map (lambda (e) (%node-key act (cdr (assq 'turn-idx e))))
                                        (reverse dropped-rev)))
                       (dirty-cone (if (pair? seed-keys)
                                     (compact-graph-dirty-cone g seed-keys)
                                     '())))
                  (if (null? dropped-rev)
                    ;; Nothing unverified above latest verified cut -> reject cleanly
                    #f
                    (let ((ok? (timeline-set-branch-entries! store session-id act kept)))
                      (if (not ok?)
                        #f
                        (let ((after (timeline-merkle-audit store session-id)))
                          `((rolled-back         . #t)
                            (session-id          . ,session-id)
                            (active-branch       . ,act)
                            (restored-turn       . ,tgt-turn)
                            (restored-cursor     . ,tgt-cur)
                            (restored-proof-cert . ,tgt-cert)
                            (dropped-turns       . ,(length dropped-rev))
                            (dirty-cone-nodes    . ,dirty-cone)
                            (dirty-cone-dropped  . ,(length dirty-cone))
                            (scc-acyclic         . ,(and after (cdr (assq 'scc-acyclic after))))
                            (chain-valid         . ,(and after (cdr (assq 'chain-valid after))))
                            (dag-merkle-root     . ,(if after (cdr (assq 'dag-merkle-root after)) 0))
                            (active-turns        . ,(if after (cdr (assq 'active-turns after)) 0))
                            (verified-cuts       . ,(if after (cdr (assq 'verified-cuts after)) 0)))))))))
               (else
                (lp (cdr xs) (cons (car xs) dropped-rev)))))))))))

;;; ============================================================================
;;; Content-Addressed Formal Proof Cache (`ProofOracleCache.`)
;;; ============================================================================

(.def (ProofOracleCache. self [EpistemicEngine.])
  engine-id:  'proof-oracle-cache
  role:       'content-addressed-formal-proof-cache
  tbl:        #f
  mtx:        #f
  hits-box:   #f
  misses-box: #f)

(def (make-proof-oracle-cache)
  (.o (:: @ ProofOracleCache.)
    tbl:        (make-hash-table)
    mtx:        (make-mutex 'kont-proof-oracle-cache)
    hits-box:   (box 0)
    misses-box: (box 0)))

(def (proof-cache-stats cache)
  (let ((mtx (.@ cache mtx)))
    (mutex-lock! mtx)
    (let ((res `((hits    . ,(unbox (.@ cache hits-box)))
                 (misses  . ,(unbox (.@ cache misses-box)))
                 (entries . ,(hash-length (.@ cache tbl))))))
      (mutex-unlock! mtx)
      res)))

(def (%derive-cert-from-verdict verdict)
  (let* ((ok? (and (pair? verdict) (let ((p (assq 'passed verdict))) (and p (cdr p)))))
         (pc  (and (pair? verdict) (let ((p (assq 'proof-cert verdict))) (and p (cdr p)))))
         (sy  (or (and (pair? verdict) (let ((p (assq 'sysml-subprocs verdict))) (and p (cdr p)))) 0))
         (cb  (or (and (pair? verdict) (let ((p (assq 'cbmc-subprocs verdict))) (and p (cdr p)))) 0)))
    (cond
     ((not ok?) "")
     ((and (string? pc) (> (string-length pc) 0)) pc)
     ((and (> sy 0) (> cb 0)) "sysml+cbmc:ok")
     ((> sy 0) "sysml:ok")
     ((> cb 0) "cbmc:ok")
     (else "verifier:ok"))))

(def (wrap-verifier-with-proof-cache cache oracle-tag min-ple-required base-verifier (bypass-cache? #f))
  ;; Wraps any formal verifier (`sysml`, `cbmc`, `dual`) with a content-addressed
  ;; proof ledger keyed by `(oracle-tag, min-ple, slot, tokens, ple-lookups, nan-inf)`.
  (lambda (bname slot mid res)
    (let* ((toks (cdr (assq 'total-tokens res)))
           (ple  (cdr (assq 'total-ple-lookups res)))
           (nan  (cdr (assq 'total-nan-inf res)))
           (key  (list oracle-tag min-ple-required slot toks ple nan))
           (mtx  (.@ cache mtx))
           (tbl  (.@ cache tbl))
           (hit  (and (not bypass-cache?)
                      (begin
                        (mutex-lock! mtx)
                        (let ((v (hash-get tbl key)))
                          (when v
                            (set-box! (.@ cache hits-box) (+ (unbox (.@ cache hits-box)) 1)))
                          (mutex-unlock! mtx)
                          v)))))
      (if hit
        `((passed         . ,(cdr (assq 'passed hit)))
          (subprocess     . #f)
          (sysml-subprocs . 0)
          (cbmc-subprocs  . 0)
          (cache-hit      . #t)
          (proof-cert     . ,(cdr (assq 'proof-cert hit)))
          (oracle-bin     . ,(string-append (cdr (assq 'oracle-bin hit)) ":cached")))
        (let* ((raw  (base-verifier bname slot mid res))
               (ok?  (if (pair? raw) (not (not (cdr (assq 'passed raw)))) (not (not raw))))
               (obin (or (and (pair? raw) (let ((p (assq 'oracle-bin raw))) (and p (cdr p))))
                         "inline"))
               (cert (%derive-cert-from-verdict raw))
               (rec  `((passed     . ,ok?)
                       (oracle-bin . ,obin)
                       (proof-cert . ,cert))))
          (mutex-lock! mtx)
          (set-box! (.@ cache misses-box) (+ (unbox (.@ cache misses-box)) 1))
          (unless bypass-cache?
            (hash-put! tbl key rec))
          (mutex-unlock! mtx)
          (if (pair? raw)
            (append raw `((cache-hit . #f) (proof-cert . ,cert)))
            `((passed . ,ok?) (subprocess . #f) (sysml-subprocs . 0) (cbmc-subprocs . 0)
              (cache-hit . #f) (proof-cert . ,cert) (oracle-bin . ,obin))))))))
