;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 32 GB Metal Residency Planner, Nested Depth-2+ Savepoint Spec-Code
;;; Co-Evolution & Cross-OS-Process Distributed TCP `fast-rpc` Mesh
;;; (`server/actor-protocol/idwr-nested-triplane.ss`, `REQ-IDWR-18`, ADR-0081):
;;;
;;;   1. `plan-mesh-residency` — formal 32 GB Apple Silicon Metal working-set planner
;;;      backed by C11/SysML/CBMC `REQ-IDWR-18` (`idwr-residency-nested-coevo-admitted?`).
;;;   2. Stackable Multi-Depth Savepoint Workspace (`make-savepoint-workspace`,
;;;      `sp-ws-push!`, `sp-ws-write!`, `sp-ws-rollback-top!`, `sp-ws-commit-all!`,
;;;      `sp-ws-depth`) with 64-bit FNV-1a bit-exact verification at every depth.
;;;   3. `run-nested-spec-code-coevo!` — Depth-2 Cross-Layer Spec -> Implementation
;;;      Co-Evolution with automatic cross-layer backtracking across Savepoint frames,
;;;      parallel Actor-Fanout `clang + cbmc --z3 + sysml -strict` verification,
;;;      `:gerbil-ascent` CDCL conflict learning, and remote TCP `fast-rpc` evaluation.

(import (only-in :clan/poo/object .@ .call)
        :std/sync/atomic
        :std/sync/nursery
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/server/actor-protocol/idwr-triplane-tx
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-open-input-file host-storage-open-output-file host-storage-path-normalize host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-close-output!))

(export plan-mesh-residency
        make-savepoint-workspace
        sp-ws-depth
        sp-ws-push!
        sp-ws-write!
        sp-ws-rollback-top!
        sp-ws-commit-all!
        run-nested-spec-code-coevo!)

;;; =========================================================================
;;; 1. Formal 32 GB Metal Working-Set Residency Planner (`REQ-IDWR-18`)
;;; =========================================================================
(def (plan-mesh-residency (model-footprints-mb : :list)
                          metal-working-set-mb: (metal-ws-mb 25559)
                          os-floor-mb: (os-floor-mb 5120)
                          emmu-overhead-mb: (emmu-mb 128)
                          remote-isolated?: (remote-iso? #t))
  (let* ((sum-models (let lp ((ms model-footprints-mb) (acc 0))
                       (if (null? ms) acc (lp (cdr ms) (fx+ acc (cdar ms))))))
         (active-mb (fx+ sum-models emmu-mb))
         (admitted? (idwr-residency-nested-coevo-admitted?
                      metal-ws-mb os-floor-mb active-mb 2 0 1 1 (if remote-iso? 1 0)))
         (headroom-mb (- metal-ws-mb active-mb)))
    `((admitted-co-resident? . ,admitted?)
      (mode . ,(if admitted? 'co-resident-admitted 'requires-cold-strata-or-remote-rpc))
      (metal-working-set-mb . ,metal-ws-mb)
      (os-floor-mb . ,os-floor-mb)
      (active-resident-mb . ,active-mb)
      (headroom-mb . ,headroom-mb)
      (remote-rpc-isolated? . ,remote-iso?)
      (models . ,model-footprints-mb))))

;;; =========================================================================
;;; 2. Stackable Multi-Depth Savepoint Disk Workspace (Depth 1..8)
;;; =========================================================================
(def (%sp-canonical-root (dir : :string)) => :string
  (let* ((norm (host-storage-path-normalize dir))
         (n    (string-length norm)))
    (if (and (fx> n 1) (char=? (string-ref norm (fx- n 1)) #\/))
      (substring norm 0 (fx- n 1))
      norm)))

(def %sp-tmp-seq (make-atomic-fxbox 0))

(def (%next-sp-tmp-suffix) => :string
  (let ((n (fx+ 1 (atomic-fxbox+/fetch! %sp-tmp-seq 1 (memory-order acquire-release)))))
    (string-append ".sp." (number->string (host-process-current-pid)) "." (number->string n) ".tmp")))

(def (%sp-read-file (path : :string))
  (let ((p (host-storage-open-input-file path)))
    (let lp ((acc '()))
      (let ((ch (read-char p)))
        (if (eof-object? ch)
          (begin (host-port-close-input! p) (list->string (reverse acc)))
          (lp (cons ch acc)))))))

(def (%sp-write-atomic! (path : :string) (content : :string))
  (let ((tmp (string-append path (%next-sp-tmp-suffix))))
    (let ((p (host-storage-open-output-file tmp)))
      (display content p)
      (force-output p)
      (host-port-close-output! p))
    (host-storage-rename-file tmp path)
    #t))

;; Vector layout: #(savepoint-ws root-dir stack-of-frames)
;; Each frame is `(cons snaps-ht posts-ht)`.
(def (make-savepoint-workspace (root-dir : :string))
  (unless (host-storage-file-exists? root-dir) (host-storage-create-directory* root-dir))
  (vector 'savepoint-ws (%sp-canonical-root root-dir) '()))

(def (sp-ws-depth spws)
  (length (vector-ref spws 2)))

(def (sp-ws-push! spws)
  (let ((stk (vector-ref spws 2)))
    (when (fx>= (length stk) 8)
      (error "Savepoint stack exceeds REQ-IDWR-18 max depth 8"))
    (vector-set! spws 2 (cons (cons (make-hash-table) (make-hash-table)) stk))
    (sp-ws-depth spws)))

(def (sp-ws-write! spws rel-path (content : :string))
  (let ((stk (vector-ref spws 2)))
    (when (null? stk)
      (error "sp-ws-write! requires an active savepoint frame"))
    (let* ((root (vector-ref spws 1))
           (top (car stk))
           (snaps (car top))
           (posts (cdr top))
           (full (tx-workspace-resolve-path root rel-path))
           (parent (path-directory full)))
      (unless (host-storage-file-exists? parent)
        (host-storage-create-directory* parent))
      (unless (hash-get snaps rel-path)
        (if (host-storage-file-exists? full)
          (let ((orig (%sp-read-file full)))
            (hash-put! snaps rel-path (list #t orig (tx-string-fnv64 orig))))
          (hash-put! snaps rel-path (list #f "" #f))))
      (%sp-write-atomic! full content)
      (let ((d (tx-string-fnv64 content)))
        (hash-put! posts rel-path d)
        d))))

(def (sp-ws-rollback-top! spws)
  (let ((stk (vector-ref spws 2)))
    (when (null? stk)
      (error "sp-ws-rollback-top! on empty savepoint stack"))
    (let* ((root (vector-ref spws 1))
           (depth-before (length stk))
           (top (car stk))
           (snaps (car top))
           (entries (hash->list snaps))
           (mutated (length entries))
           (exact 0))
      (for-each
        (lambda (kv)
          (let* ((rel (car kv))
                 (info (cdr kv))
                 (existed? (car info))
                 (orig (cadr info))
                 (orig-dig (caddr info))
                 (full (tx-workspace-resolve-path root rel)))
            (if existed?
              (begin
                (%sp-write-atomic! full orig)
                (when (equal? (tx-file-fnv64 full) orig-dig)
                  (set! exact (fx+ exact 1))))
              (begin
                (when (host-storage-file-exists? full) (host-storage-delete-file full))
                (unless (host-storage-file-exists? full)
                  (set! exact (fx+ exact 1)))))))
        entries)
      (vector-set! spws 2 (cdr stk))
      `((depth-before . ,depth-before)
        (depth-after . ,(sp-ws-depth spws))
        (files-mutated . ,mutated)
        (files-digest-exact . ,exact)
        (all-exact? . ,(fx= exact mutated))))))

(def (sp-ws-commit-all! spws)
  (let* ((root (vector-ref spws 1))
         (stk (vector-ref spws 2))
         (final-posts (make-hash-table)))
    ;; Merge from oldest frame to newest frame so newest post-digest wins
    (for-each
      (lambda (frame)
        (for-each
          (lambda (kv) (hash-put! final-posts (car kv) (cdr kv)))
          (hash->list (cdr frame))))
      (reverse stk))
    (let* ((entries (hash->list final-posts))
           (mutated (length entries))
           (exact 0))
      (for-each
        (lambda (kv)
          (when (equal? (tx-file-fnv64 (tx-workspace-resolve-path root (car kv))) (cdr kv))
            (set! exact (fx+ exact 1))))
        entries)
      (vector-set! spws 2 '())
      `((files-mutated . ,mutated)
        (files-digest-exact . ,exact)
        (depth-after . 0)
        (all-exact? . ,(fx= exact mutated))))))

;;; =========================================================================
;;; 3. Nested Depth-2 Cross-Layer Spec-Code Co-Evolution Engine (`REQ-IDWR-18`)
;;; =========================================================================
(def (%parallel-run-verifiers verifiers idx probs cand)
  (let ((res
         (parallel-map
           (lambda (v)
             (let-values (((ok? note) (.call v verify-candidate #f idx probs cand)))
               (cons ok? note)))
           verifiers)))
    (let lp ((rs res) (all-ok #t) (notes '()))
      (if (null? rs)
        (values all-ok (reverse notes))
        (lp (cdr rs) (and all-ok (caar rs)) (cons (cdar rs) notes))))))

(def (%rank-by-probs probs)
  (let lp ((i 0) (ps probs) (acc '()))
    (if (null? ps)
      (let sort-lp ((xs acc) (sorted '()))
        (if (null? xs)
          sorted
          (let* ((x (car xs))
                 (ins (let ins-lp ((ys sorted))
                        (if (or (null? ys) (> (cdr x) (cdar ys)))
                          (cons x ys)
                          (cons (car ys) (ins-lp (cdr ys)))))))
            (sort-lp (cdr xs) ins))))
      (lp (fx+ i 1) (cdr ps) (cons (cons i (car ps)) acc)))))

;; `spec-cands`: list of alists with `(id . sym) (files . ((rel . text) ...))`
;; `impl-cands-fn`: `(lambda (spec-cand) -> list of alists with (id . sym) (tags . (sym ...)) (files . ((rel . text) ...)))`
(def (run-nested-spec-code-coevo! (ws-root : :string)
                                  (req-domain : :fixnum)
                                  (question-tokens : :s32vector)
                                  (spec-cands : :list)
                                  impl-cands-fn
                                  evaluator
                                  (verifiers : :list)
                                  metal-working-set-mb: (metal-ws-mb 25559)
                                  active-resident-mb: (active-mb 2428)
                                  remote-rpc-isolated?: (remote-iso? #t))
  (let* ((spws (make-savepoint-workspace ws-root))
         (spec-eval (.call evaluator evaluate #f req-domain question-tokens spec-cands))
         (spec-order (%rank-by-probs (cdr (assq 'probs spec-eval))))
         (spec-attempts 0)
         (impl-attempts 0)
         (inner-rollbacks 0)
         (cross-layer-backtracks 0)
         (cdcl-skipped 0)
         (ascent-tx-rejected 0)
         (req18-checks 0)
         (all-learned '()))
    (let spec-lp ((s-ord spec-order))
      (if (null? s-ord)
        `((verified? . #f)
          (spec-attempts . ,spec-attempts)
          (impl-attempts . ,impl-attempts)
          (inner-rollbacks . ,inner-rollbacks)
          (cross-layer-backtracks . ,cross-layer-backtracks)
          (cdcl-skipped . ,cdcl-skipped)
          (ascent-tx-rejected . ,ascent-tx-rejected)
          (learned-tags . ,all-learned)
          (req18-checks . ,req18-checks)
          (final-depth . ,(sp-ws-depth spws)))
        (let* ((s-idx (caar s-ord))
               (spec (list-ref spec-cands s-idx)))
          (let-values (((sp-ok? sp-tag _sp-rep) (tx-plan-admit-with-ascent spec)))
            (if (not sp-ok?)
              (begin
                (set! ascent-tx-rejected (fx+ ascent-tx-rejected 1))
                (unless (memq sp-tag all-learned)
                  (set! all-learned (cons sp-tag all-learned)))
                (spec-lp (cdr s-ord)))
              (let* ((s-files (cdr (assq 'files spec)))
                     (_ (set! spec-attempts (fx+ spec-attempts 1)))
                     (_ (sp-ws-push! spws))
                     (_ (for-each (lambda (fc) (sp-ws-write! spws (car fc) (cdr fc))) s-files))
                     (impl-cands (impl-cands-fn spec))
                     (impl-eval (.call evaluator evaluate #f req-domain question-tokens impl-cands))
                     (impl-probs (cdr (assq 'probs impl-eval)))
                     (impl-order (%rank-by-probs impl-probs))
                     (cstore (make-cdcl-clause-store)))
                (let impl-lp ((i-ord impl-order))
                  (if (null? i-ord)
                    ;; All Layer-2 implementations failed under this Spec -> CROSS-LAYER BACKTRACK!
                    (let* ((rb1 (sp-ws-rollback-top! spws))
                           (d-after (cdr (assq 'depth-after rb1)))
                           (f-mut (max 1 (cdr (assq 'files-mutated rb1))))
                           (f-ex (max 1 (cdr (assq 'files-digest-exact rb1))))
                           (ok18 (idwr-residency-nested-coevo-admitted?
                                   metal-ws-mb 5120 active-mb 2 d-after f-ex f-mut
                                   (if remote-iso? 1 0))))
                      (unless (and (cdr (assq 'all-exact? rb1)) ok18)
                        (error "REQ-IDWR-18 cross-layer spec rollback violated" rb1))
                      (set! cross-layer-backtracks (fx+ cross-layer-backtracks 1))
                      (set! req18-checks (fx+ req18-checks 1))
                      (spec-lp (cdr s-ord)))
                    (let* ((i-idx (caar i-ord))
                           (impl (list-ref impl-cands i-idx))
                           (tags (let ((t (assq 'tags impl))) (if t (cdr t) '())))
                           (conflicts (cdcl-store-conflicts cstore)))
                      (if (and (not (null? conflicts))
                               (not (let chk ((ts tags))
                                      (cond ((null? ts) #t)
                                            ((memq (car ts) conflicts) #f)
                                            (else (chk (cdr ts)))))))
                        (begin
                          (set! cdcl-skipped (fx+ cdcl-skipped 1))
                          (impl-lp (cdr i-ord)))
                        (let-values (((im-ok? im-tag _im-rep) (tx-plan-admit-with-ascent impl)))
                          (if (not im-ok?)
                            (begin
                              (set! ascent-tx-rejected (fx+ ascent-tx-rejected 1))
                              (cdcl-store-learn! cstore im-tag)
                              (unless (memq im-tag all-learned)
                                (set! all-learned (cons im-tag all-learned)))
                              (impl-lp (cdr i-ord)))
                            (let* ((_ (set! impl-attempts (fx+ impl-attempts 1)))
                                   (_ (sp-ws-push! spws))
                                   (i-files (cdr (assq 'files impl)))
                                   (_ (for-each (lambda (fc) (sp-ws-write! spws (car fc) (cdr fc))) i-files)))
                              (let-values (((all-ok? notes) (%parallel-run-verifiers verifiers i-idx impl-probs impl)))
                                (if all-ok?
                                  (let* ((cm (sp-ws-commit-all! spws))
                                         (f-mut (max 1 (cdr (assq 'files-mutated cm))))
                                         (f-ex (max 1 (cdr (assq 'files-digest-exact cm))))
                                         (ok18 (idwr-residency-nested-coevo-admitted?
                                                 metal-ws-mb 5120 active-mb 2 0 f-ex f-mut
                                                 (if remote-iso? 1 0))))
                                    (unless (and (cdr (assq 'all-exact? cm)) ok18)
                                      (error "REQ-IDWR-18 nested commit violated" cm))
                                    (set! req18-checks (fx+ req18-checks 1))
                                    `((verified? . #t)
                                      (winning-spec-id . ,(cdr (assq 'id spec)))
                                      (winning-impl-id . ,(cdr (assq 'id impl)))
                                      (verifier-notes . ,notes)
                                      (spec-attempts . ,spec-attempts)
                                      (impl-attempts . ,impl-attempts)
                                      (inner-rollbacks . ,inner-rollbacks)
                                      (cross-layer-backtracks . ,cross-layer-backtracks)
                                      (cdcl-skipped . ,cdcl-skipped)
                                      (ascent-tx-rejected . ,ascent-tx-rejected)
                                      (learned-tags . ,all-learned)
                                      (req18-checks . ,req18-checks)
                                      (workspace-commit . ,cm)
                                      (final-depth . ,(sp-ws-depth spws))))
                                  (begin
                                    (for-each (lambda (n)
                                                (unless (memq n '(clang-ws-clean cbmc-ws-proven sysml-ws-valid))
                                                  (cdcl-store-learn! cstore n)
                                                  (unless (memq n all-learned)
                                                    (set! all-learned (cons n all-learned)))))
                                              notes)
                                    (let* ((rb2 (sp-ws-rollback-top! spws))
                                           (d-after (cdr (assq 'depth-after rb2)))
                                           (f-mut (max 1 (cdr (assq 'files-mutated rb2))))
                                           (f-ex (max 1 (cdr (assq 'files-digest-exact rb2))))
                                           (ok18 (idwr-residency-nested-coevo-admitted?
                                                   metal-ws-mb 5120 active-mb 2 d-after f-ex f-mut
                                                   (if remote-iso? 1 0))))
                                      (unless (and (cdr (assq 'all-exact? rb2)) ok18)
                                        (error "REQ-IDWR-18 inner impl rollback violated" rb2))
                                      (set! inner-rollbacks (fx+ inner-rollbacks 1))
                                      (set! req18-checks (fx+ req18-checks 1))
                                      (impl-lp (cdr i-ord)))))))))))))))))))))
