;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Red-Team Verification for RFC-0006 F14 / F15 / F16 Operational Lifecycle
;;; (`runtime/inference-context/lifecycle.ss`, `SelectiveConeRetractionAndPackStoreRecall.lean`
;;; Theorems 1..5 & `[RED-NEG 86..90]`):
;;;   1. F14 Lossless Tier-3 PackStore demotion & 0-regret cold wake bijection
;;;      (`hot_bytes + pack_bytes` strictly conserved, exact raw text & content hash,
;;;      QSBR slab retirement, Stratum-0 immutability `[RED-NEG 87]`).
;;;   2. F15 Selective CoW MVCC `Cone+(u)` causal retraction (`O(blast_radius)`):
;;;      zero ghost atoms/edges in `Cone+(u)` (`[RED-NEG 88]`), 100% orthogonal
;;;      sibling branch preservation, `SCC = 0`, Stratum-0 refusal (`[RED-NEG 89]`),
;;;      and exact QSBR slab reclamation after reader unpin.
;;;   3. F16 Active-vs-Flat block transfer dominance ratio accounting.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/inference-context/types
        :tao3k/kontinuum/runtime/inference-context/objects
        :tao3k/kontinuum/runtime/inference-context/lifecycle)

(export lifecycle-retraction-packstore-pbt-test)

(def (%make-seed-graph)
  (let* ((s0 (make-empty-org-context-snapshot "cut-lifecycle-pbt"))
         (root (org-context-atom "root" 0 0 '() 0 12 "* Root Node\n" 1001
                                 #t #t 'org-root "slab:root:e1" 1 1
                                 '() '() '() 0.0 0.0)))
    (let-values (((_ok0 _w0 s1) (org-context-add-atom s0 root)))
      ;; Branch A: root -> a1 -> a2 -> a3 (3-node causal chain to test F15 Cone+ retraction)
      (let-values (((_ok1 _w1 s2) (org-context-extend-causal-branch s1 "root" "a1" 1 "Branch A step 1 claim." 'FOLLOWS)))
        (let-values (((_ok2 _w2 s3) (org-context-extend-causal-branch s2 "a1" "a2" 1 "Branch A step 2 derived." 'DERIVED_FROM)))
          (let-values (((_ok3 _w3 s4) (org-context-extend-causal-branch s3 "a2" "a3" 1 "Branch A step 3 conclusion." 'DERIVED_FROM)))
            ;; Orthogonal Branch B: root -> b1 -> b2 (must remain 100% intact!)
            (let-values (((_ok4 _w4 s5) (org-context-extend-causal-branch s4 "root" "b1" 1 "Branch B orthogonal quiet fact." 'FOLLOWS)))
              (let-values (((_ok5 _w5 s6) (org-context-extend-causal-branch s5 "b1" "b2" 1 "Branch B dependent check." 'DERIVED_FROM)))
                s6))))))))

(def lifecycle-retraction-packstore-pbt-test
  (test-suite "RFC-0006 F14/F15/F16 Operational Lifecycle (PackStore & Selective Cone+ MVCC)"

    (test-case "1. F14 Tier-3 PackStore Non-Destructive Demote & 0-Regret Wake ([RED-NEG 86..87])"
      (let* ((snap (%make-seed-graph))
             (pack (make-empty-org-packstore))
             (orig-total (org-snapshot-total-bytes snap))
             (b2-orig (org-snapshot-find-atom snap "b2"))
             (b2-len (string-length (org-context-atom-raw-text b2-orig)))
             (b2-hash (org-context-atom-content-hash b2-orig)))
        ;; [RED-NEG 87]: Stratum-0 root anchor MUST refuse demotion fail-closed
        (let-values (((ok0 why0 _s0 _p0)
                      (org-context-demote-atom-to-packstore snap pack "root")))
          (check ok0 => #f)
          (check why0 => 'stratum-zero-anchor-immutable))
        ;; Demote quiet-past leaf `b2` to Tier-3 PackStore
        (let-values (((ok1 why1 s1 p1)
                      (org-context-demote-atom-to-packstore snap pack "b2")))
          (check ok1 => #t)
          (check why1 => 'demoted-to-packstore)
          ;; Hot GPU bytes shrink strictly by `b2-len`, total durable bytes 100% conserved!
          (check (org-snapshot-total-bytes s1) => (- orig-total b2-len))
          (check (org-packstore-total-bytes p1) => b2-len)
          (check (+ (org-snapshot-total-bytes s1) (org-packstore-total-bytes p1)) => orig-total)
          (check (org-snapshot-find-atom s1 "b2") => #f)
          (check (org-packstore-contains? p1 "b2") => #t)
          (check (org-snapshot-scc-zero? s1) => #t)
          ;; Non-stationary query shift: wake `b2` from Tier-3 PackStore -> 0-regret exact recall!
          (let-values (((ok2 why2 woken s2 p2)
                        (org-context-wake-atom-from-packstore s1 p1 "b2")))
            (check ok2 => #t)
            (check why2 => 'woken-from-packstore)
            (check (org-context-atom-raw-text woken) => (org-context-atom-raw-text b2-orig))
            (check (org-context-atom-content-hash woken) => b2-hash)
            (check (org-snapshot-total-bytes s2) => orig-total)
            (check (org-packstore-total-bytes p2) => 0)
            (check (org-packstore-count p2) => 0)
            (check (org-snapshot-has-edge? s2 "b1" "b2" 'DERIVED_FROM) => #t)
            (check (org-snapshot-scc-zero? s2) => #t)))))

    (test-case "2. F15 Selective CoW MVCC Cone+ Retraction: Zero-Ghost & Orthogonal Preservation ([RED-NEG 88..89])"
      (let* ((snap (%make-seed-graph))
             (orig-count (org-snapshot-atom-count snap))
             (b1-before (org-snapshot-find-atom snap "b1"))
             (b2-before (org-snapshot-find-atom snap "b2")))
        ;; [RED-NEG 89]: Stratum-0 anchor retraction refused fail-closed
        (let-values (((ok0 why0 blast0 _ids0 _s0)
                      (org-context-retract-causal-cone snap "root")))
          (check ok0 => #f)
          (check why0 => 'stratum-zero-anchor-immutable)
          (check blast0 => 0))
        ;; Compute Cone+(a1) == '("a1" "a2" "a3") (strictly < total 6 atoms!)
        (let ((cone (org-context-compute-causal-cone snap "a1")))
          (check cone => '("a1" "a2" "a3")))
        ;; Pin a concurrent reader at epoch 1 before selective CoW retraction
        (let ((pinned (org-context-pin-reader-epoch snap 1)))
          (let-values (((ok1 why1 blast1 ids1 s1)
                        (org-context-retract-causal-cone pinned "a1")))
            (check ok1 => #t)
            (check why1 => 'causal-cone-retracted)
            (check blast1 => 3)
            (check (< blast1 orig-count) => #t)
            (check ids1 => '("a1" "a2" "a3"))
            (check (org-context-snapshot-epoch s1) => (+ (org-context-snapshot-epoch pinned) 1))
            ;; [RED-NEG 88] Zero-Ghost: NONE of a1, a2, a3 or their edges survive!
            (for-each
              (lambda (gone)
                (check (org-snapshot-find-atom s1 gone) => #f))
              '("a1" "a2" "a3"))
            (check (org-snapshot-has-edge? s1 "root" "a1" '*) => #f)
            (check (org-snapshot-has-edge? s1 "a1" "a2" '*) => #f)
            (check (org-snapshot-has-edge? s1 "a2" "a3" '*) => #f)
            ;; Orthogonal Branch B and Root remain 100% lossless & intact!
            (check (org-snapshot-atom-count s1) => 3)
            (check (org-context-atom-raw-text (org-snapshot-find-atom s1 "b1"))
                   => (org-context-atom-raw-text b1-before))
            (check (org-context-atom-raw-text (org-snapshot-find-atom s1 "b2"))
                   => (org-context-atom-raw-text b2-before))
            (check (org-snapshot-has-edge? s1 "b1" "b2" 'DERIVED_FROM) => #t)
            (check (org-snapshot-scc-zero? s1) => #t)
            ;; QSBR guard: slab retired at epoch 1 CANNOT be reclaimed while reader pins epoch 1
            (let-values (((rec-bad why-rec _s2)
                          (org-context-qsbr-reclaim-slab s1 "slab:a1:e1")))
              (check rec-bad => #f)
              (check why-rec => 'qsbr-active-reader-pins-epoch))
            ;; Release reader -> QSBR reclamation succeeds cleanly!
            (let ((unpinned (org-context-release-reader-epoch s1 1)))
              (let-values (((rec-ok why-ok _s3)
                            (org-context-qsbr-reclaim-slab unpinned "slab:a1:e1")))
                (check rec-ok => #t)
                (check why-ok => 'slab-reclaimed)))))))

    (test-case "3. F16 Active-vs-Flat Transfer Ratio & POO Prototype Contract"
      (check (org-context-cxl-transfer-ratio 64 8) => 8.0)
      (check (> (org-context-cxl-transfer-ratio 1000000 8192) 120.0) => #t)
      (check ((.@ OrgContextLifecycleEngine. cxl-transfer-ratio) 32 4) => 8.0))))
