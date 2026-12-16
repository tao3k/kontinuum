;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; (`REQ-IDWR-52`): Formal Proof-Carrying Merkle DAG Ledger built on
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
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :std/algorithm/graph :std/algorithm/scc :std/algorithm/witness :std/sync/atomic :std/sync/concurrent
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/server/delimited-control/session-timeline
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export
  idwr-proof-merkle-dag-admitted?
  idwr-persistent-proof-scc-sched-admitted?
  idwr-verified-workflow-admitted?
  idwr-resilient-wf-diff-admitted?
  ProofOracleCache.
  make-proof-oracle-cache
  proof-cache-stats
  proof-cache-save-disk!
  proof-cache-load-disk!
  wrap-verifier-with-proof-cache
  timeline-merkle-audit
  timeline-witness-diff
  timeline-diff-snapshots
  timeline-rollback-to-verified!
  schedule-epistemic-subgraph proof-ledger-fault-count reset-proof-ledger-fault-count!)

(def %wf-planner-gate (make-completion-fifo-gate 'proof-ledger-wf-planner))
(def %wf-planner-box (make-atomic-box #f))
(def (%wf-planner-fns!)
  (or (atomic-box-ref %wf-planner-box (memory-order acquire))
      (with-completion-fifo-gate %wf-planner-gate
        (or (atomic-box-ref %wf-planner-box (memory-order acquire))
            (let* ((m "tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner")
                   (_ (unless (hash-key? __modules m) (load-module m)))
                   (p (cons (eval 'tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner#ascent-verify-workflow-schedule)
                            (eval 'tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner#ascent-workflow-ready-frontier))))
              (atomic-box-set! %wf-planner-box p (memory-order release)) p)))))
(def *proof-ledger-fault-count* (make-atomic-fxbox 0))
(def (proof-ledger-fault-count) => :fixnum (atomic-fxbox-ref *proof-ledger-fault-count* (memory-order acquire)))
(def (reset-proof-ledger-fault-count!) => :void (atomic-fxbox-set! *proof-ledger-fault-count* 0 (memory-order release)) (void))
(def (%proof-ledger-record-fault! _e) (atomic-fxbox-fetch-add! *proof-ledger-fault-count* 1 (memory-order relaxed)) (void))
(def (%proof-ledger-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *proof-ledger-fault-count* 1 (memory-order relaxed)) #f)

(def (idwr-proof-merkle-dag-admitted? scc-acyclic merkle-valid verified-cuts
                                      cache-hits dirty-dropped rollback-cert-ok
                                      max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-proof-merkle-dag-admitted
         scc-acyclic merkle-valid verified-cuts cache-hits dirty-dropped
         rollback-cert-ok max-ab coord-gpu nan)))

(def (idwr-persistent-proof-scc-sched-admitted? cache-reloaded tamper-rej cross-hits
                                                cycle-broken post-acyclic cp-tasks
                                                max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-persistent-proof-sched-admitted
         cache-reloaded tamper-rej cross-hits cycle-broken post-acyclic cp-tasks
         max-ab coord-gpu nan)))

(def (idwr-verified-workflow-admitted? cycle-acyclic vsteps-sealed auto-rb dirty-healed
                                       final-cert-ok sse-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-verified-workflow-admitted
         cycle-acyclic vsteps-sealed auto-rb dirty-healed final-cert-ok sse-ok
         max-ab coord-gpu nan)))

(def (idwr-resilient-wf-diff-admitted? sigkill-rec autoheal-ok wt-id-ok wt-div-cnt
                                       tamper-rej zero-500 max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-resilient-wf-diff-admitted
         sigkill-rec autoheal-ok wt-id-ok wt-div-cnt tamper-rej zero-500
         max-ab coord-gpu nan)))

(def (%fnv1a-str s) (fnv32-string s))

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
  (let ((acc +fnv32-offset+))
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
              (node-digests         . ,(let ndlp ((ord 0) (acc '()))
                                         (if (>= ord n)
                                           (reverse acc)
                                           (let* ((k (compact-graph-key g ord))
                                                  (e (hash-get node-tbl k))
                                                  (md (vector-ref leaf-v ord))
                                                  (pc (if e (timeline-entry-proof-cert e) "")))
                                             (ndlp (+ ord 1) (cons (list k md pc) acc))))))
              (turn-ledger          . ,ledger))))))))

(def (timeline-witness-diff audit-a audit-b)
  ;; O(k log N) exact leaf diff across two compatible `WitnessTree` snapshots.
  (let ((wta (and (pair? audit-a) (cdr (assq 'witness-tree audit-a))))
        (wtb (and (pair? audit-b) (cdr (assq 'witness-tree audit-b)))))
    (if (and (WitnessTree? wta) (WitnessTree? wtb)
             (= (witness-tree-size wta) (witness-tree-size wtb)))
      (witness-tree-diff wta wtb)
      #f)))

(def (%resolve-snapshot-audit store src)
  ;; Resolves either a live session (`"session:<id>"`) or a sealed on-disk snapshot
  ;; path into a full `timeline-merkle-audit` without mutating `store`.
  (if (or (not (string? src)) (= (string-length src) 0))
    #f
    (if (string-prefix? "session:" src)
      (and store (timeline-merkle-audit store (substring src 8 (string-length src))))
      (let* ((tmp (make-session-timeline-store))
             (ld  (timeline-load-disk! tmp src "__diff_snap__")))
        (if (not ld)
          #f
          (timeline-merkle-audit tmp "__diff_snap__"))))))

(def (timeline-diff-snapshots store source-a source-b)
  ;; (`REQ-IDWR-55`): Fail-closed cross-PID `WitnessTree` Merkle diff
  ;; over two FNV-1a-sealed on-disk session DAG snapshots (or live `session:<id>`).
  (let ((aud-a (%resolve-snapshot-audit store source-a))
        (aud-b (%resolve-snapshot-audit store source-b)))
    (if (or (not aud-a) (not aud-b)
            (not (cdr (assq 'chain-valid aud-a)))
            (not (cdr (assq 'chain-valid aud-b))))
      #f
      (let* ((ga    (cdr (assq 'compact-graph aud-a)))
             (na    (cdr (assq 'node-count aud-a)))
             (nb    (cdr (assq 'node-count aud-b)))
             (ra    (cdr (assq 'dag-merkle-root aud-a)))
             (rb    (cdr (assq 'dag-merkle-root aud-b)))
             (nds-a (cdr (assq 'node-digests aud-a)))
             (nds-b (cdr (assq 'node-digests aud-b)))
             (tbl-a (make-hash-table))
             (tbl-b (make-hash-table)))
        (for-each (lambda (x) (hash-put! tbl-a (car x) (cdr x))) nds-a)
        (for-each (lambda (x) (hash-put! tbl-b (car x) (cdr x))) nds-b)
        (let* ((added '())
               (removed '())
               (changed '())
               (cert-chg '()))
          (for-each
            (lambda (x)
              (let* ((k  (car x))
                     (da (cadr x))
                     (ca (caddr x))
                     (vb (hash-get tbl-b k)))
                (cond
                 ((not vb)
                  (set! removed (cons k removed)))
                 (else
                  (when (not (= da (car vb)))
                    (set! changed (cons k changed)))
                  (when (not (equal? ca (cadr vb)))
                    (set! cert-chg (cons k cert-chg)))))))
            nds-a)
          (for-each
            (lambda (x)
              (let ((k (car x)))
                (unless (hash-key? tbl-a k)
                  (set! added (cons k added))
                  (when (> (string-length (caddr x)) 0)
                    (set! cert-chg (cons k cert-chg))))))
            nds-b)
          (let* ((wt-ords (timeline-witness-diff aud-a aud-b))
                 (wt-used (not (not wt-ords)))
                 (wt-keys (if wt-ords
                            (map (lambda (o) (compact-graph-key ga o)) wt-ords)
                            '()))
                 (add-l   (reverse added))
                 (rem-l   (reverse removed))
                 (chg-l   (reverse changed))
                 (crt-l   (reverse cert-chg))
                 (tot-d   (+ (length add-l) (length rem-l) (length chg-l)))
                 (same?   (and (= ra rb) (= na nb) (= tot-d 0))))
            `((source-a             . ,source-a)
              (source-b             . ,source-b)
              (both-seals-valid     . ,(and (cdr (assq 'all-seals-valid aud-a))
                                            (cdr (assq 'all-seals-valid aud-b))))
              (both-acyclic         . ,(and (cdr (assq 'scc-acyclic aud-a))
                                            (cdr (assq 'scc-acyclic aud-b))))
              (node-count-a         . ,na)
              (node-count-b         . ,nb)
              (dag-merkle-root-a    . ,ra)
              (dag-merkle-root-b    . ,rb)
              (identical            . ,same?)
              (witness-tree-diff-used . ,wt-used)
              (witness-diff-ordinals  . ,(or wt-ords '()))
              (witness-diff-keys      . ,wt-keys)
              (added-nodes          . ,add-l)
              (removed-nodes        . ,rem-l)
              (changed-nodes        . ,chg-l)
              (changed-proof-certs  . ,crt-l)
              (total-diff-count     . ,tot-d)
              (verified-cuts-a      . ,(cdr (assq 'verified-cuts aud-a)))
              (verified-cuts-b      . ,(cdr (assq 'verified-cuts aud-b)))
              (latest-proof-cert-a  . ,(cdr (assq 'latest-proof-cert aud-a)))
              (latest-proof-cert-b  . ,(cdr (assq 'latest-proof-cert aud-b))))))))))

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
                          ;; Fail closed if post-rollback Merkle audit or acyclicity fails!
                          (if (not (and after
                                        (cdr (assq 'chain-valid after))
                                        (cdr (assq 'scc-acyclic after))))
                            #f
                            `((rolled-back         . #t)
                              (session-id          . ,session-id)
                              (active-branch       . ,act)
                              (restored-turn       . ,tgt-turn)
                              (restored-cursor     . ,tgt-cur)
                              (restored-proof-cert . ,tgt-cert)
                              (dropped-turns       . ,(length dropped-rev))
                              (dirty-cone-nodes    . ,dirty-cone)
                              (dirty-cone-dropped  . ,(length dirty-cone))
                              (scc-acyclic         . ,(cdr (assq 'scc-acyclic after)))
                              (chain-valid         . ,(cdr (assq 'chain-valid after)))
                              (dag-merkle-root     . ,(cdr (assq 'dag-merkle-root after)))
                              (active-turns        . ,(cdr (assq 'active-turns after)))
                              (verified-cuts       . ,(cdr (assq 'verified-cuts after)))))))))))
               (else
                (lp (cdr xs) (cons (car xs) dropped-rev)))))))))))

;;; ============================================================================
;;; Content-Addressed Formal Proof Cache (`ProofOracleCache.`)
;;; ============================================================================

(.def (ProofOracleCache. self [EpistemicEngine.])
  engine-id:  'proof-oracle-cache
  role:       'content-addressed-formal-proof-cache
  tbl:        #f
  keys-box:   #f
  mtx:        #f
  hits-box:   #f
  misses-box: #f)

(def (%proof-cache-record-key! keys-box key)
  (let cas ()
    (let ((cur (:- (atomic-box-ref keys-box (memory-order acquire)) :list)))
      (unless (member key cur)
        (let ((nxt (cons key cur)))
          (unless (eq? (atomic-box-compare-and-swap! keys-box cur nxt (memory-order acquire-release)) cur)
            (cas)))))))

(def (make-proof-oracle-cache)
  (let ((c (.o (:: @ ProofOracleCache.)
             tbl:        (make-concurrent-table 64 equal? equal?-hash)
             keys-box:   (make-atomic-box '())
             mtx:        #f
             hits-box:   (make-atomic-fxbox 0)
             misses-box: (make-atomic-fxbox 0))))
    (.@ c tbl)
    (.@ c keys-box)
    (.@ c mtx)
    (.@ c hits-box)
    (.@ c misses-box)
    c))

(def (proof-cache-stats cache)
  `((hits    . ,(atomic-fxbox-ref (.@ cache hits-box) (memory-order acquire)))
    (misses  . ,(atomic-fxbox-ref (.@ cache misses-box) (memory-order acquire)))
    (entries . ,(concurrent-table-size (.@ cache tbl)))))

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
           (tbl  (.@ cache tbl))
           (hit  (and (not bypass-cache?)
                      (let ((v (concurrent-table-ref tbl key #f)))
                        (when v
                          (atomic-fxbox-fetch-add! (.@ cache hits-box) 1 (memory-order relaxed)))
                        v))))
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
          (atomic-fxbox-fetch-add! (.@ cache misses-box) 1 (memory-order relaxed))
          (unless bypass-cache?
            (concurrent-table-set! tbl key rec)
            (%proof-cache-record-key! (.@ cache keys-box) key))
          (if (pair? raw)
            (append raw `((cache-hit . #f) (proof-cert . ,cert)))
            `((passed . ,ok?) (subprocess . #f) (sysml-subprocs . 0) (cbmc-subprocs . 0)
              (cache-hit . #f) (proof-cert . ,cert) (oracle-bin . ,obin))))))))

;;; ============================================================================
;;; (`REQ-IDWR-53`): Tamper-Evident Persistent Proof Ledger
;;; ============================================================================

(def (%sexp-seal obj)
  (%fnv1a-str (with-output-to-string (lambda () (write obj)))))

(def (%valid-proof-key? k)
  (and (list? k)
       (= (length k) 6)
       (string? (list-ref k 0))
       (exact-integer? (list-ref k 1)) (>= (list-ref k 1) 0)
       (exact-integer? (list-ref k 2))
       (exact-integer? (list-ref k 3)) (>= (list-ref k 3) 0)
       (exact-integer? (list-ref k 4)) (>= (list-ref k 4) 0)
       (exact-integer? (list-ref k 5)) (>= (list-ref k 5) 0)))

(def %proof-tmp-seq-b (make-atomic-fxbox 0))

(def (proof-cache-save-disk! cache path)
  ;; Atomically persists all content-addressed proof verdicts with per-entry AND
  ;; whole-ledger FNV-1a cryptographic seals (PID + lock-free atomic seq `.tmp -> rename-file`).
  (let* ((tbl  (.@ cache tbl))
         (keys (:- (atomic-box-ref (.@ cache keys-box) (memory-order acquire)) :list))
         (rows
           (let lp ((ks keys) (acc '()))
             (if (null? ks)
               (reverse acc)
               (let* ((k   (car ks))
                      (rec (concurrent-table-ref tbl k #f)))
                 (if rec
                   (let* ((ok?  (cdr (assq 'passed rec)))
                          (obin (cdr (assq 'oracle-bin rec)))
                          (cert (cdr (assq 'proof-cert rec)))
                          (body (list k ok? obin cert))
                          (esl  (%sexp-seal body)))
                     (lp (cdr ks) (cons (list body esl) acc)))
                   (lp (cdr ks) acc)))))))
    (if (or (null? rows) (not (string? path)) (= (string-length path) 0))
      #f
      (let* ((payload (list 'kont-idwr-proof-ledger-v1 rows))
             (eseal   (%sexp-seal payload))
             (seq     (fx+ (atomic-fxbox-fetch-add! %proof-tmp-seq-b 1 (memory-order relaxed)) 1))
             (tmp     (string-append path ".pl." (number->string (host-process-current-pid)) "." (number->string seq) ".tmp"))
             (renamed? #f))
        (try
          (host-storage-call-with-output-file (list path: tmp truncate: #t)
            (lambda (p) (write (list payload eseal) p) (newline p)))
          (host-storage-rename-file tmp path)
          (set! renamed? #t)
          (finally
            (when (and (not renamed?) (host-storage-file-exists? tmp))
              (with-catch %proof-ledger-record-fault! (lambda () (host-storage-delete-file tmp))))))
        `((saved         . #t)
          (path          . ,path)
          (entries-saved . ,(length rows))
          (envelope-seal . ,eseal))))))

(def (proof-cache-load-disk! cache path)
  ;; Fail-closed proof ledger reloader: verifies whole-ledger envelope FNV-1a seal,
  ;; every per-record FNV-1a seal, AND proof-carrying obligation soundness
  ;; (`passed == #t` requires non-empty `proof-cert`, `nan == 0`, and `ple >= min-ple`).
  (with-catch
    %proof-ledger-record-fault-false!
    (lambda ()
      (let ((rec (host-storage-call-with-input-file path read)))
        (if (not (and (list? rec) (= (length rec) 2) (list? (car rec)) (integer? (cadr rec))))
          #f
          (let* ((payload      (car rec))
                 (stored-eseal (cadr rec))
                 (calc-eseal   (%sexp-seal payload)))
            (if (not (and (= stored-eseal calc-eseal)
                          (= (length payload) 2)
                          (eq? (car payload) 'kont-idwr-proof-ledger-v1)
                          (pair? (cadr payload))))
              #f
              (let* ((rows (cadr payload))
                     (ok?  (andmap
                             (lambda (r)
                               (and (list? r) (= (length r) 2)
                                    (list? (car r)) (= (length (car r)) 4)
                                    (integer? (cadr r))
                                    (= (cadr r) (%sexp-seal (car r)))
                                    (let ((k    (list-ref (car r) 0))
                                          (pass (list-ref (car r) 1))
                                          (obin (list-ref (car r) 2))
                                          (cert (list-ref (car r) 3)))
                                      (and (%valid-proof-key? k)
                                           (boolean? pass)
                                           (string? obin)
                                           (string? cert)
                                           (or (not pass)
                                               (and (> (string-length cert) 0)
                                                    (= (list-ref k 5) 0)
                                                    (>= (list-ref k 4) (list-ref k 1))))))))
                             rows)))
                (if (not ok?)
                  #f
                  (let ((tbl (.@ cache tbl))
                        (kb  (.@ cache keys-box)))
                    (for-each
                      (lambda (r)
                        (let* ((b (car r))
                               (k (list-ref b 0)))
                          (concurrent-table-set! tbl k
                            `((passed     . ,(list-ref b 1))
                              (oracle-bin . ,(list-ref b 2))
                              (proof-cert . ,(list-ref b 3))))
                          (%proof-cache-record-key! kb k)))
                      rows)
                    `((loaded         . #t)
                      (seal-verified  . #t)
                      (entries-loaded . ,(length rows))
                      (envelope-seal  . ,stored-eseal))))))))))))

;;; ============================================================================
;;; (`REQ-IDWR-53`): `:std/algorithm/scc` Cycle-Breaking Critical-Path
;;; Epistemic Subgraph Scheduler under Single-Active-Big-MoE (`active_big <= 1`)
;;; ============================================================================

(def (%compact-graph-edge-alist g n)
  (let elp ((u 0) (acc '()))
    (if (>= u n) acc
      (let ((uid (compact-graph-key g u)))
        (elp (+ u 1)
             (append (map (lambda (v) (cons uid (compact-graph-key g v)))
                          (compact-graph-neighbors g u))
                     acc))))))

(def (schedule-epistemic-subgraph task-specs)
  (if (or (not (pair? task-specs)) (null? task-specs))
    #f
    (let* ((spec-tbl (make-hash-table))
           (dup-or-bad? #f)
           (ids      (map (lambda (s)
                            (let* ((ip (and (pair? s) (assq 'id s)))
                                   (id (and ip (cdr ip)))
                                   (wp (and (pair? s) (assq 'weight s)))
                                   (w  (if wp (cdr wp) 1)))
                              (if (or (not id) (hash-key? spec-tbl id)
                                      (not (real? w)) (not (finite? w)))
                                (set! dup-or-bad? #t)
                                (hash-put! spec-tbl id s))
                              id))
                          task-specs)))
      (if dup-or-bad?
        #f
        (let* ((g0       (make-compact-graph
                       ids
                       (lambda (id)
                         (let* ((s (hash-get spec-tbl id))
                                (d (and s (assq 'deps s))))
                           (if (and d (list? (cdr d))) (cdr d) '())))))
           (n        (compact-graph-node-count g0))
           (part0    (compact-graph-scc g0))
           (cyclic?  (not (scc-partition-acyclic? part0)))
           (scc0     (scc-partition-count part0))
           (filt-vec (if cyclic? (scc-break-cycle-edges part0) #f))
           (broken
             (if (not cyclic?)
               '()
               (let lp ((u 0) (acc '()))
                 (if (>= u n)
                   (reverse acc)
                   (let* ((uid   (compact-graph-key g0 u))
                          (orig  (map (lambda (v) (compact-graph-key g0 v))
                                      (compact-graph-neighbors g0 u)))
                          (kept  (vector-ref filt-vec u))
                          (drops (filter-map (lambda (dst) (and (not (member dst kept)) (cons uid dst))) orig)))
                     (lp (+ u 1) (append drops acc)))))))
           (g-dag    (if cyclic?
                       (make-compact-graph
                         ids
                         (lambda (id) (vector-ref filt-vec (compact-graph-ordinal g0 id))))
                       g0))
           (part-dag (if cyclic? (compact-graph-scc g-dag) part0))
           (acyc-ok? (scc-partition-acyclic? part-dag))
           (w-vec    (make-vector n 1)))
      (let lp ((u 0))
        (when (< u n)
          (let* ((id (compact-graph-key g-dag u))
                 (s  (hash-get spec-tbl id))
                 (w  (or (and s (let ((p (assq 'weight s))) (and p (cdr p)))) 1)))
            (vector-set! w-vec u (max 1 w)))
          (lp (+ u 1))))
      (let* ((cp-vec  (scc-critical-path-weights part-dag w-vec))
             (rev-dag (compact-graph-reverse g-dag))
             (rem-dep (make-vector n 0))
             (done-v  (make-vector n #f)))
        (let lp ((u 0))
          (when (< u n)
            (vector-set! rem-dep u (compact-graph-out-degree g-dag u))
            (lp (+ u 1))))
        ;; Critical-path LPT + model-affinity Kahn topological wave scheduler
        (let loop ((scheduled '()) (cur-model #f) (switches 0) (count 0))
          (if (>= count n)
            (let* ((order      (reverse scheduled))
                   (ord-ids    (map (lambda (s) (cdr (assq 'id s))) order))
                   (pre-edges  (%compact-graph-edge-alist g0 n))
                   (post-edges (%compact-graph-edge-alist g-dag n))
                   (tenants    (filter-map (lambda (s)
                                             (let ((tp (assq 'tenant s)))
                                               (and tp (cdr tp) (cons (cdr (assq 'id s)) (cdr tp)))))
                                           task-specs))
                   (cp-alist   (let clp ((u 0) (acc '()))
                                 (if (>= u n) (reverse acc)
                                   (clp (+ u 1) (cons (cons (compact-graph-key g-dag u) (vector-ref cp-vec u)) acc)))))
                   (wfp        (%wf-planner-fns!)))
              (let-values (((asc-ok? asc-rep)
                            ((car wfp) ids pre-edges post-edges ord-ids tenants: tenants)))
                (if (not (and asc-ok?
                              (eq? (not (not cyclic?))
                                   (not (not (cdr (assq 'was-cyclic asc-rep)))))))
                  #f
                  (let-values (((_fr-ok? fr-rep)
                                ((cdr wfp) ids post-edges '() '())))
                    `((was-cyclic            . ,cyclic?)
                      (post-break-acyclic    . ,acyc-ok?)
                      (scc-count-before      . ,scc0)
                      (scc-count-after       . ,(scc-partition-count part-dag))
                      (broken-cycle-edges    . ,broken)
                      (broken-cycle-count    . ,(length broken))
                      (model-switches        . ,switches)
                      (ascent-engine         . "gerbil-ascent-semi-naive")
                      (ascent-verified       . #t)
                      (ascent-pre-cycles     . ,(cdr (assq 'pre-cycle-nodes asc-rep)))
                      (ascent-initial-ready  . ,(if (and fr-rep (assq 'ready-tasks fr-rep))
                                                  (cdr (assq 'ready-tasks fr-rep))
                                                  '()))
                      (critical-path-weights . ,cp-alist)
                      (execution-order       . ,order))))))
            (let ((best-u
                    (let find ((u 0) (bu -1) (b-cp -1) (b-aff -1))
                      (if (>= u n)
                        bu
                        (if (and (not (vector-ref done-v u)) (= (vector-ref rem-dep u) 0))
                          (let* ((id   (compact-graph-key g-dag u))
                                 (s    (hash-get spec-tbl id))
                                 (mid  (cdr (assq 'model s)))
                                 (cp   (vector-ref cp-vec u))
                                 (aff  (if (and cur-model (equal? mid cur-model)) 1 0)))
                            (if (or (< bu 0)
                                    (> cp b-cp)
                                    (and (= cp b-cp) (> aff b-aff)))
                              (find (+ u 1) u cp aff)
                              (find (+ u 1) bu b-cp b-aff)))
                          (find (+ u 1) bu b-cp b-aff))))))
              (if (< best-u 0)
                #f
                (let* ((id   (compact-graph-key g-dag best-u))
                       (s    (hash-get spec-tbl id))
                       (mid  (cdr (assq 'model s)))
                       (cp   (vector-ref cp-vec best-u))
                       (sw+  (if (and cur-model (not (equal? cur-model mid))) (+ switches 1) switches)))
                  (vector-set! done-v best-u #t)
                  ;; Decrement unsatisfied prerequisite count for all dependents of `best-u`
                  (compact-graph-for-each-neighbor
                    rev-dag best-u
                    (lambda (dep-u)
                      (vector-set! rem-dep dep-u (- (vector-ref rem-dep dep-u) 1))))
                  (loop (cons (append s `((cp-weight . ,cp))) scheduled)
                        mid sw+ (+ count 1)))))))))))))
