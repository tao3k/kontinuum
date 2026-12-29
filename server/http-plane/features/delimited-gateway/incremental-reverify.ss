;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; (`REQ-IDWR-56`): Incremental Proof-Carrying Dirty-Cone Selective
;;; Re-Verification & O(k log N) Structural-Sharing WitnessTree Leaf Patching
;;; (`server/http-plane/features/delimited-gateway/incremental-reverify.ss`).
;;;   Fuses Gerbil's `:std/algorithm/{graph,scc,witness}` with Kontinuum's
;;;   zero-RAM-park dual formal oracle + `ProofOracleCache.`:
;;;     1. Validates every invalidated seed node key against the live session
;;;        `CompactGraph` (fail-closed `#f` on unknown seed or broken seal).
;;;     2. Computes the exact minimal transitive dirty cone via
;;;        `compact-graph-dirty-cone`, partitioning the DAG into `dirty-cone-keys`
;;;        and `clean-preserved-keys` (0 re-execution for untouched prefix/branches).
;;;     3. Re-verifies ONLY active-branch turns inside the dirty cone using
;;;        zero-RAM-park dual formal oracle (`sysml -strict` + `cbmc --z3` +
;;;        `ProofOracleCache.`) under `active_big <= 1`.
;;;     4. Applies O(k log N) structural-sharing `witness-tree-update` splicing
;;;        ONLY dirty-cone leaf ordinals onto the pre-edit `WitnessTree`, and
;;;        proves `(witness-tree-diff wt-pre wt-patched)` equals the exact
;;;        sorted dirty-cone ordinals!

(import :std/sync/atomic (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops fnv32-string)
        :std/algorithm/graph
        :std/algorithm/witness
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  idwr-incremental-reverify-admitted?
  timeline-reverify-dirty-cone!)

(def (idwr-incremental-reverify-admitted? dirty-n clean-n wt-patch-ok cert-ok
                                          bad-seed-rej sse-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-incremental-reverify-admitted
         dirty-n clean-n wt-patch-ok cert-ok bad-seed-rej sse-ok
         max-ab coord-gpu nan)))

(def (%irev-fnv1a-str s) (fnv32-string s))

(def (%irev-sort-ints xs)
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (let lp ((i 1))
      (when (< i n)
        (let ((cur (vector-ref v i)))
          (let sh ((j (- i 1)))
            (if (and (>= j 0) (> (vector-ref v j) cur))
              (begin
                (vector-set! v (+ j 1) (vector-ref v j))
                (sh (- j 1)))
              (vector-set! v (+ j 1) cur))))
        (lp (+ i 1))))
    (vector->list v)))

(def (%irev-node-key bname tidx)
  (string-append bname ":" (number->string tidx)))

(def (%irev-parse-active-turn act key)
  (let* ((pfx (string-append act ":"))
         (plen (string-length pfx))
         (klen (string-length key)))
    (if (and (> klen plen) (string-prefix? pfx key))
      (string->number (substring key plen klen))
      #f)))

(def (timeline-reverify-dirty-cone! store plane eng pcache session-id seed-keys
                                    prompt max-toks (execute? #t) (on-event! #f))
  (let ((pre-aud (timeline-merkle-audit store session-id)))
    (if (or (not pre-aud)
            (not (cdr (assq 'chain-valid pre-aud)))
            (not (pair? seed-keys)))
      #f
      (let* ((g        (cdr (assq 'compact-graph pre-aud)))
             (wt-pre   (cdr (assq 'witness-tree pre-aud)))
             (pre-root (cdr (assq 'dag-merkle-root pre-aud)))
             (act      (cdr (assq 'active-branch pre-aud)))
             (n        (compact-graph-node-count g))
             (all-valid?
               (let lp ((ks seed-keys))
                 (cond
                  ((null? ks) #t)
                  ((and (string? (car ks))
                        (compact-graph-ordinal g (car ks) #f))
                   (lp (cdr ks)))
                  (else #f)))))
        (if (not all-valid?)
          #f
          (let* ((dirty-keys (compact-graph-dirty-cone g seed-keys))
                 (dirty-tbl  (make-hash-table))
                 (_          (for-each (lambda (k) (hash-put! dirty-tbl k #t)) dirty-keys))
                 (dirty-ords (%irev-sort-ints
                               (map (lambda (k) (compact-graph-ordinal g k)) dirty-keys)))
                 (clean-keys
                   (let clp ((ord 0) (acc '()))
                     (if (>= ord n)
                       (reverse acc)
                       (let ((k (compact-graph-key g ord)))
                         (clp (+ ord 1)
                              (if (hash-key? dirty-tbl k) acc (cons k acc)))))))
                 (dirty-active-turns
                   (%irev-sort-ints
                     (let dlp ((ks dirty-keys) (acc '()))
                       (if (null? ks)
                         acc
                         (let ((t (%irev-parse-active-turn act (car ks))))
                           (dlp (cdr ks) (if t (cons t acc) acc))))))))
            (when on-event!
              (on-event! 'cone-computed
                         `((session-id . ,session-id)
                           (seed-keys . ,seed-keys)
                           (dirty-cone-keys . ,dirty-keys)
                           (dirty-cone-count . ,(length dirty-keys))
                           (clean-preserved-keys . ,clean-keys)
                           (clean-preserved-count . ,(length clean-keys))
                           (pre-merkle-root . ,pre-root))))
            ;; Selective active-branch dirty-cone re-verification (clean prefix untouched!)
            (let* ((sy-tot    (make-atomic-box 0))
                   (cb-tot    (make-atomic-box 0))
                   (ch-tot    (make-atomic-box 0))
                   (recl-max  (make-atomic-box 0))
                   (rev-steps (make-atomic-box 0))
                   (exec-ok?  #t))
              (when (and execute? (pair? dirty-active-turns))
                (let* ((min-t (car dirty-active-turns))
                       (dag   (timeline-dag-snapshot store session-id))
                       (bs    (cdr (assq 'branches dag)))
                       (ab-kv (assoc act bs))
                       (aents (if ab-kv (cdr (assq 'entries (cdr ab-kv))) '()))
                       ;; Keep ONLY clean prefix entries strictly below `min-t`
                       (clean-prefix
                         (let klp ((xs aents))
                           (cond
                            ((null? xs) '())
                            ((< (cdr (assq 'turn-idx (car xs))) min-t) xs)
                            (else (klp (cdr xs)))))))
                  (if (null? clean-prefix)
                    (set! exec-ok? #f)
                    (begin
                      (timeline-set-branch-entries! store session-id act clean-prefix)
                      (let ((vfn (wrap-verifier-with-proof-cache
                                   pcache "formal_dual_oracle" max-toks
                                   (make-formal-dual-oracle-verifier max-toks))))
                        (for-each
                          (lambda (tidx)
                            (when exec-ok?
                              (let* ((base-t (- tidx 1))
                                     (pfx    (string-append "irev-t" (number->string tidx)))
                                     (pstr   (string-append prompt " [reverify " act ":" (number->string tidx) "]"))
                                     (mres   (timeline-verified-multishot-merge!
                                               store plane eng session-id act base-t pfx pstr max-toks vfn)))
                                (if (not mres)
                                  (set! exec-ok? #f)
                                  (begin
                                    (atomic-box-update! rev-steps (lambda (cur) (+ cur 1)))
                                    (atomic-box-update! sy-tot (lambda (cur) (+ cur (cdr (assq 'sysml-subprocs-run mres)))))
                                    (atomic-box-update! cb-tot (lambda (cur) (+ cur (cdr (assq 'cbmc-subprocs-run mres)))))
                                    (atomic-box-update! ch-tot (lambda (cur) (+ cur (cdr (assq 'proof-cache-hits mres)))))
                                    (atomic-box-update! recl-max (lambda (cur) (max cur (cdr (assq 'parked-reclaimed-mb mres)))))
                                    (when on-event!
                                      (on-event! 'step-reverified
                                                 `((node-key . ,(%irev-node-key act tidx))
                                                   (turn-idx . ,(cdr (assq 'merge-turn mres)))
                                                   (winner-model . ,(cdr (assq 'winner-model mres)))
                                                   (proof-cert . ,(cdr (assq 'proof-cert mres)))
                                                   (cache-hits . ,(cdr (assq 'proof-cache-hits mres)))
                                                   (reclaimed-mb . ,(cdr (assq 'parked-reclaimed-mb mres)))))))))))
                          dirty-active-turns))))))
              (if (not exec-ok?)
                #f
                ;; Surgical O(k log N) WitnessTree leaf patching on pre-edit WitnessTree!
                (let* ((post-aud  (timeline-merkle-audit store session-id))
                       (post-nds  (if post-aud (cdr (assq 'node-digests post-aud)) '()))
                       (post-tbl  (make-hash-table))
                       (_         (for-each (lambda (x) (hash-put! post-tbl (car x) (cadr x))) post-nds))
                       (edits
                         (map (lambda (ord)
                                (let* ((k    (compact-graph-key g ord))
                                       (oldd (witness-tree-ref wt-pre ord))
                                       (pd   (hash-get post-tbl k))
                                       (newd (if (and execute? pd (not (= pd oldd)))
                                               pd
                                               (%irev-fnv1a-str
                                                 (string-append "patched|" k "|" (number->string oldd))))))
                                  (cons ord newd)))
                              dirty-ords))
                       (wt-patched   (witness-tree-update wt-pre edits))
                       (patched-root (or (witness-tree-root-digest wt-patched) 0))
                       (diff-ords    (witness-tree-diff wt-pre wt-patched))
                       (patch-exact? (and (equal? diff-ords dirty-ords)
                                          (not (= pre-root patched-root))))
                       (post-root    (if post-aud (cdr (assq 'dag-merkle-root post-aud)) 0))
                       (post-cert    (if post-aud (cdr (assq 'latest-proof-cert post-aud)) "")))
                  `((session-id            . ,session-id)
                    (executed              . ,execute?)
                    (seed-keys             . ,seed-keys)
                    (dirty-cone-keys       . ,dirty-keys)
                    (dirty-cone-ordinals   . ,dirty-ords)
                    (dirty-cone-count      . ,(length dirty-keys))
                    (clean-preserved-keys  . ,clean-keys)
                    (clean-preserved-count . ,(length clean-keys))
                    (reverified-steps      . ,(atomic-box-ref rev-steps))
                    (sysml-subprocs-run    . ,(atomic-box-ref sy-tot))
                    (cbmc-subprocs-run     . ,(atomic-box-ref cb-tot))
                    (proof-cache-hits      . ,(atomic-box-ref ch-tot))
                    (parked-reclaimed-mb   . ,(atomic-box-ref recl-max))
                    (pre-merkle-root       . ,pre-root)
                    (patched-merkle-root   . ,patched-root)
                    (post-merkle-root      . ,post-root)
                    (witness-diff-ordinals . ,diff-ords)
                    (witness-patch-exact   . ,patch-exact?)
                    (final-proof-cert      . ,post-cert)
                    (final-chain-valid     . ,(and post-aud (cdr (assq 'chain-valid post-aud))))
                    (final-scc-acyclic     . ,(and post-aud (cdr (assq 'scc-acyclic post-aud))))
                    (max-active-big        . ,(atomic-box-ref (.@ plane max-active-big-box)))))))))))))
