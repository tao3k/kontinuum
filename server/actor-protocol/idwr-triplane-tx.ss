;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tri-Plane Transactional Epistemic Synthesis
;;; (`server/actor-protocol/idwr-triplane-tx.ss`, `REQ-IDWR-17`, ADR-0081):
;;;
;;;   1. Multi-File Atomic Workspace Transaction (`make-tx-workspace`, `tx-workspace-write!`,
;;;      `tx-workspace-rollback!`, `tx-workspace-commit!`) with 64-bit FNV-1a digest checks.
;;;   2. Universal Profile-Parameterized Live GPU Native Proposer (`GpuModelProposerEngine.`,
;;;      `make-gpu-proposer-engine`): invokes `idwr-emmu-scope-generate-tokens!`
;;;      directly on the live EMMU Scope (CoW fork, 0 re-prefill, parent bit-intact) for ANY
;;;      `ModelProfile.` (`OpenJev4bDecisionProfile.`, `Qwen4MoeModelProfile.`, `Gemma4Moe26BModelProfile.`).
;;;   3. Distributed Remote TCP `fast-rpc` Evaluator (`RemoteFastRpcEvaluatorEngine.`,
;;;      `make-remote-fastrpc-evaluator-engine`): routes `OP_IDWR_DECIDE` (`opcode 16`)
;;;      waves over live loopback/network TCP to a coalescing `idwr-mesh-actor` service.
;;;   4. Workspace-Aware Formal Verifier Oracles (`make-workspace-clang-oracle`,
;;;      `make-workspace-cbmc-oracle`, `make-workspace-sysml-oracle`) running directly against
;;;      mutated multi-file repositories on disk in parallel Actor-Fanout threads.
;;;   5. Tri-Plane Atomic `epistemic-amb` Loop (`run-triplane-epistemic-tx!`):
;;;      simultaneously binds Neural Plane (zero-syscall single-mmap `PackStore` rewind),
;;;      Workspace Plane (atomic multi-file rollback/commit), and Symbolic Plane
;;;      (`:gerbil-ascent` CDCL conflict learning) under `REQ-IDWR-17`.

(import (only-in :clan/poo/object .def .o .@ .call .has? force-object)
        :std/sync/atomic
        :std/sync/nursery
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid host-process-resolve-executable host-process-run-capture)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-string)
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-decode
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/actor-protocol/idwr-formal-oracles
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-type host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-open-input-file host-storage-open-output-file host-storage-path-normalize host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-c-compiler host-port-close-input! host-port-close-output!))

(export tx-string-fnv64
        tx-file-fnv64
        tx-workspace-safe-rel-path?
        tx-workspace-resolve-path
        tx-plan-admit-with-ascent
        make-tx-workspace
        tx-workspace-write!
        tx-workspace-rollback!
        tx-workspace-commit!
        GpuModelProposerEngine.
        make-gpu-proposer-engine
        RemoteFastRpcEvaluatorEngine.
        make-remote-fastrpc-evaluator-engine
        make-workspace-clang-oracle
        make-workspace-cbmc-oracle
        make-workspace-sysml-oracle
        run-triplane-epistemic-tx! idwr-triplane-tx-fault-count reset-idwr-triplane-tx-fault-count!)
(def *idwr-triplane-tx-fault-count* (make-atomic-fxbox 0)) (def (idwr-triplane-tx-fault-count) => :fixnum (atomic-fxbox-ref *idwr-triplane-tx-fault-count* (memory-order acquire))) (def (reset-idwr-triplane-tx-fault-count!) => :void (atomic-fxbox-set! *idwr-triplane-tx-fault-count* 0 (memory-order release)) (void)) (def (%idwr-triplane-tx-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *idwr-triplane-tx-fault-count* 1 (memory-order relaxed)) #f)

;;; =========================================================================
;;; 1. FNV-1a 64-bit File Digests & Multi-File Atomic Workspace Transactions
;;; =========================================================================
(def (tx-string-fnv64 (s : :string)) (fnv64-string s))

(def (%read-file-string (path : :string))
  (let ((p (host-storage-open-input-file path)))
    (let lp ((acc '()))
      (let ((ch (read-char p)))
        (if (eof-object? ch)
          (begin (host-port-close-input! p) (list->string (reverse acc)))
          (lp (cons ch acc)))))))

(def %tx-tmp-seq (make-atomic-fxbox 0))

(def (%next-tx-tmp-suffix) => :string
  (let ((n (fx+ 1 (atomic-fxbox+/fetch! %tx-tmp-seq 1 (memory-order acquire-release)))))
    (string-append ".tx." (number->string (host-process-current-pid)) "." (number->string n) ".tmp")))

(def (%write-file-atomic! (path : :string) (content : :string))
  (let ((tmp (string-append path (%next-tx-tmp-suffix))))
    (let ((p (host-storage-open-output-file tmp)))
      (display content p)
      (force-output p)
      (host-port-close-output! p))
    (host-storage-rename-file tmp path)
    #t))

(def (tx-file-fnv64 (path : :string))
  (if (host-storage-file-exists? path)
    (tx-string-fnv64 (%read-file-string path))
    #f))

;; Fail-closed relative path predicate (`ADR-0173`, `REQ-JPROTO-84`):
;; rejects non-strings, empty paths, leading `/`, NUL bytes, backslashes, `:`
;; drive prefixes, empty segments (`//`), `.` and ` traversal segments.
(def (tx-workspace-safe-rel-path? rel) => :boolean
  (if (and (string? rel)
           (let ((n (string-length rel)))
             (and (fx> n 0)
                  (not (char=? (string-ref rel 0) #\/))
                  (not (char=? (string-ref rel (fx- n 1)) #\/))
                  (let lp ((i 0) (seg-start 0))
                    (if (fx>= i n)
                      (let ((slen (fx- i seg-start)))
                        (and (fx> slen 0)
                             (not (and (fx= slen 1) (char=? (string-ref rel seg-start) #\.)))
                             (not (and (fx= slen 2)
                                       (char=? (string-ref rel seg-start) #\.)
                                       (char=? (string-ref rel (fx+ seg-start 1)) #\.)))))
                      (let ((ch (string-ref rel i)))
                        (cond
                         ((or (char=? ch #\nul) (char=? ch #\\) (char=? ch #\:)) #f)
                         ((char=? ch #\/)
                          (let ((slen (fx- i seg-start)))
                            (and (fx> slen 0)
                                 (not (and (fx= slen 1) (char=? (string-ref rel seg-start) #\.)))
                                 (not (and (fx= slen 2)
                                           (char=? (string-ref rel seg-start) #\.)
                                           (char=? (string-ref rel (fx+ seg-start 1)) #\.)))
                                 (lp (fx+ i 1) (fx+ i 1)))))
                         (else (lp (fx+ i 1) seg-start)))))))))
    #t #f))

(def (%canonical-dir-no-slash (dir : :string)) => :string
  (let* ((norm (host-storage-path-normalize dir))
         (n    (string-length norm)))
    (if (and (fx> n 1) (char=? (string-ref norm (fx- n 1)) #\/))
      (substring norm 0 (fx- n 1))
      norm)))

(def (%path-is-symlink? (p : :string)) => :boolean
  (if (with-catch
        %idwr-triplane-tx-record-fault-false!
        (lambda () (eq? (host-file-info-type (host-storage-file-info p #f)) 'symbolic-link)))
    #t #f))

;; Resolve `rel` strictly inside `root-dir`, rejecting traversal and symlink escapes.
(def (tx-workspace-resolve-path (root-dir : :string) rel) => :string
  (unless (tx-workspace-safe-rel-path? rel)
    (error "tx-workspace: unsafe relative path rejected fail-closed" rel))
  (let* ((croot  (%canonical-dir-no-slash root-dir))
         (prefix (string-append croot "/"))
         (parts  (string-split rel #\/))
         (deepest croot))
    ;; Reject any existing symlink at any intermediate component or target leaf,
    ;; tracking the deepest existing ancestor for canonical prefix verification.
    (let lp ((ps parts) (cur croot))
      (when (pair? ps)
        (let ((next (string-append cur "/" (car ps))))
          (when (%path-is-symlink? next)
            (error "tx-workspace: symlink escape rejected fail-closed" rel next))
          (when (host-storage-file-exists? next)
            (set! deepest next))
          (lp (cdr ps) next))))
    (let ((norm-anc (%canonical-dir-no-slash deepest)))
      (unless (or (string=? norm-anc croot)
                  (and (fx> (string-length norm-anc) (string-length prefix))
                       (string-prefix? prefix norm-anc)))
        (error "tx-workspace: canonical ancestor escapes workspace root" rel norm-anc croot))
      (string-append prefix rel))))

(def (make-tx-workspace (root-dir : :string))
  (unless (host-storage-file-exists? root-dir) (host-storage-create-directory* root-dir))
  (vector 'tx-workspace (%canonical-dir-no-slash root-dir) (make-hash-table) (make-hash-table)))

(def (tx-workspace-write! ws rel-path (content : :string))
  (let* ((root (vector-ref ws 1))
         (snaps (vector-ref ws 2))
         (posts (vector-ref ws 3))
         (full (tx-workspace-resolve-path root rel-path))
         (parent (path-directory full)))
    (unless (host-storage-file-exists? parent)
      (host-storage-create-directory* parent))
    (unless (hash-get snaps rel-path)
      (if (host-storage-file-exists? full)
        (let ((orig (%read-file-string full)))
          (hash-put! snaps rel-path (list #t orig (tx-string-fnv64 orig))))
        (hash-put! snaps rel-path (list #f "" #f))))
    (%write-file-atomic! full content)
    (let ((d (tx-string-fnv64 content)))
      (hash-put! posts rel-path d)
      d)))

(def (tx-workspace-rollback! ws)
  (let* ((root (vector-ref ws 1))
         (snaps (vector-ref ws 2))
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
              (%write-file-atomic! full orig)
              (when (equal? (tx-file-fnv64 full) orig-dig)
                (set! exact (fx+ exact 1))))
            (begin
              (when (host-storage-file-exists? full) (host-storage-delete-file full))
              (unless (host-storage-file-exists? full)
                (set! exact (fx+ exact 1)))))))
      entries)
    (vector-set! ws 2 (make-hash-table))
    (vector-set! ws 3 (make-hash-table))
    `((files-mutated . ,mutated)
      (files-digest-exact . ,exact)
      (all-exact? . ,(fx= exact mutated)))))

(def (tx-workspace-commit! ws)
  (let* ((root (vector-ref ws 1))
         (posts (vector-ref ws 3))
         (entries (hash->list posts))
         (mutated (length entries))
         (exact 0))
    (for-each
      (lambda (kv)
        (let* ((rel (car kv))
               (want-dig (cdr kv))
               (full (tx-workspace-resolve-path root rel)))
          (when (equal? (tx-file-fnv64 full) want-dig)
            (set! exact (fx+ exact 1)))))
      entries)
    (vector-set! ws 2 (make-hash-table))
    (vector-set! ws 3 (make-hash-table))
    `((files-mutated . ,mutated)
      (files-digest-exact . ,exact)
      (all-exact? . ,(fx= exact mutated)))))

;;; =========================================================================
;;; 2. Live GPU Profile-Parameterized Proposer & Remote TCP fast-rpc Evaluator
;;; =========================================================================
(.def (GpuModelProposerEngine. self [ModelProposerEngine.])
  engine-id:        'gpu-proposer
  role:             'proposer
  prompt-tokens:    (s32vector 1)
  max-new-tokens:   4
  eos-token-id:     -1
  tokens->cands:    (lambda (_toks _ctx) '())
  propose:
    (lambda (ctx)
      (let* ((pscope (cdr (assq 'parent-scope ctx)))
             (dom (cdr (assq 'req-domain ctx)))
             (pt (.@ self prompt-tokens))
             (max-new (.@ self max-new-tokens))
             (eos (.@ self eos-token-id))
             (mapper (.@ self tokens->cands))
             (gen (idwr-emmu-scope-generate-tokens!
                    pscope dom pt max-new-tokens: max-new eos-token-id: eos)))
        (unless (and gen (> (s32vector-length gen) 0))
          (error "GpuModelProposerEngine GPU decode failed" (.@ self engine-id)))
        (let ((raw (mapper gen ctx)))
          (map (lambda (c)
                 (append c (list (cons 'proposer-id (.@ self engine-id))
                                 (cons 'profile (.@ self profile))
                                 (cons 'gpu-generated-tokens gen))))
               raw)))))

(def (make-gpu-proposer-engine eid prof ptoks mapper
                                      max-new-tokens: (max-new 4)
                                      eos-token-id: (eos -1))
  (let ((inst (.o (:: @ GpuModelProposerEngine.)
                  engine-id: eid
                  profile: prof
                  prompt-tokens: ptoks
                  max-new-tokens: max-new
                  eos-token-id: eos
                  tokens->cands: mapper)))
    (force-object inst)
    inst))

(.def (RemoteFastRpcEvaluatorEngine. self [EpistemicEngine.])
  engine-id:  'remote-fastrpc-evaluator
  role:       'evaluator
  actor-name: "idwr-remote-eval"
  port:       19420
  seq-box:    (make-atomic-fxbox 1000)
  evaluate:
    (lambda (parent-scope req-domain question-tokens candidates)
      (let* ((aname (.@ self actor-name))
             (p (.@ self port))
             (sb (.@ self seq-box))
             (seq (:- (atomic-fxbox-fetch-add! sb 1 (memory-order acquire-release)) :fixnum))
             (k (length candidates))
             (req (encode-fast-rpc-idwr-decide aname req-domain 0 k 0 0 0 seq +frpc-flag-req+))
             (dec (idwr-tcp-exchange-frame p req))
             (slot (min (cdr (assq 'chosen-slot dec)) (max 0 (fx- k 1))))
             (probs (let lp ((i 0) (acc '()))
                      (if (fx>= i k)
                        (reverse acc)
                        (lp (fx+ i 1)
                            (cons (if (fx= i slot) 0.90 (- (/ 0.10 (max 1 (fx- k 1))) (* i 0.0001))) acc))))))
        `((chosen-slot . ,slot)
          (confidence  . 0.90)
          (probs       . ,probs)
          (remote-fast-rpc . ,dec)))))

(for-each force-object
          (list GpuModelProposerEngine. RemoteFastRpcEvaluatorEngine.))

(def (make-remote-fastrpc-evaluator-engine eid tcp-port actor-name: (aname "idwr-remote-eval"))
  (let ((inst (.o (:: @ RemoteFastRpcEvaluatorEngine.)
                  engine-id: eid
                  actor-name: aname
                  port: tcp-port
                  seq-box: (make-atomic-fxbox 2000))))
    (force-object inst)
    inst))

;;; =========================================================================
;;; 3. Workspace-Aware Real Formal Oracles (clang + cbmc --z3 + sysml)
;;; =========================================================================
(def (%substr? (hay : :string) (needle : :string)) => :boolean
  (rc-string-contains? hay needle))

(def (%read-all-str port)
  (let lp ((acc '()))
    (let ((ch (read-char port)))
      (if (eof-object? ch)
        (list->string (reverse acc))
        (lp (cons ch acc))))))

(def (%run-cmd-capture (bin : :string) (args : :list))
  (let-values (((st out _to?) (host-process-run-capture bin args stderr-to-stdout?: #t)))
    (values (fx= st 0) out)))

(def (make-workspace-clang-oracle eid (root-dir : :string) (rel-c-file : :string)
                                  clang-bin: (cbin #f))
  (let ((resolved (or cbin (host-default-c-compiler))))
    (make-verifier-engine
      eid
      (lambda (_self _cand-scope _cand-idx _probs _prov)
        (let-values (((ok out)
                      (%run-cmd-capture resolved
                        (list "-fsyntax-only" "-Wall" "-Werror" "-std=c11"
                              (string-append "-I" root-dir)
                              (tx-workspace-resolve-path root-dir rel-c-file)))))
          (cond
            (ok (values #t 'clang-ws-clean))
            ((%substr? out "undeclared") (values #f 'clang-undeclared-identifier))
            ((%substr? out "incompatible") (values #f 'clang-type-mismatch))
            (else (values #f 'clang-compile-error))))))))

(def (make-workspace-cbmc-oracle eid (root-dir : :string) (rel-c-file : :string)
                                 cbmc-bin: (cbin #f))
  (let ((resolved (or cbin (host-process-resolve-executable "cbmc") "cbmc")))
    (make-verifier-engine
      eid
      (lambda (_self _cand-scope _cand-idx _probs _prov)
        (let-values (((ok out)
                      (%run-cmd-capture resolved
                        (list "--z3" "--bounds-check"
                              "--signed-overflow-check" "--unsigned-overflow-check"
                              (string-append "-I" root-dir)
                              (tx-workspace-resolve-path root-dir rel-c-file)))))
          (cond
            (ok (values #t 'cbmc-ws-proven))
            ((or (%substr? out "arithmetic overflow") (%substr? out "underflow"))
             (values #f 'cbmc-overflow))
            ((%substr? out "array bounds") (values #f 'cbmc-bounds-violation))
            ((%substr? out "assertion") (values #f 'cbmc-assertion-failure))
            (else (values #f 'cbmc-verification-failed))))))))

(def (make-workspace-sysml-oracle eid (root-dir : :string) (rel-sysml-file : :string)
                                  (audit-calc : :string)
                                  sysml-bin: (sbin #f))
  (let ((resolved (or sbin (host-process-resolve-executable "sysml") "sysml")))
    (make-verifier-engine
      eid
      (lambda (_self _cand-scope _cand-idx _probs _prov)
        (let-values (((ok out)
                      (%run-cmd-capture resolved
                        (list "-strict" "-no-record-cache" "-validate"
                              "-calc" audit-calc
                              (tx-workspace-resolve-path root-dir rel-sysml-file)))))
          (cond
            ((and ok (%substr? out "= true")) (values #t 'sysml-ws-valid))
            ((%substr? out "= false") (values #f 'sysml-audit-false))
            (else (values #f 'sysml-validation-error))))))))

;;; =========================================================================
;;; 4. Tri-Plane Atomic Transactional `epistemic-amb` Execution Loop (`REQ-IDWR-17`)
;;; =========================================================================
(def (%parallel-verify-all verifiers child-scope cand-idx probs cand)
  (let ((res
         (parallel-map
           (lambda (v)
             (let-values (((ok? note) (.call v verify-candidate child-scope cand-idx probs cand)))
               (cons ok? note)))
           verifiers)))
    (let lp ((rs res) (all-ok #t) (notes '()))
      (if (null? rs)
        (values all-ok (reverse notes))
        (lp (cdr rs) (and all-ok (caar rs)) (cons (cdar rs) notes))))))

(def (%cand-tags cand)
  (let ((t (assq 'tags cand))) (if t (cdr t) '())))

(def (%cand-files cand)
  (let ((f (assq 'files cand))) (if f (cdr f) '())))

(def (%cand-patch-units cand)
  (let ((u (assq 'patch-units cand))) (if u (cdr u) #f)))

;; Pre-write fail-closed admission gate (`ADR-0176`, `REQ-JPROTO-87`):
;; validates every candidate relative path via `tx-workspace-safe-rel-path?`
;; AND runs compiled `:gerbil-ascent` Kernel #3 (`ascent-verify-tx-dag-conflicts`)
;; over either explicit `(patch-units ...)` or plain `(files ...)` declarations
;; BEFORE mutating a single byte on disk.
;; Returns `(values ok? reason-tag detail-alist)`.
(def (tx-plan-admit-with-ascent cand)
  (let* ((units (%cand-patch-units cand))
         (files (%cand-files cand))
         (patch-deps '())
         (patch-writes '())
         (unsafe-paths '()))
    (if (list? units)
      (for-each
        (lambda (u)
          (let* ((pid  (let ((p (assq 'id u))) (and p (cdr p))))
                 (deps (let ((d (assq 'deps u))) (if (and d (list? (cdr d))) (cdr d) '())))
                 (ufs  (let ((f (assq 'files u))) (if (and f (list? (cdr f))) (cdr f) '()))))
            (for-each
              (lambda (d) (set! patch-deps (cons (cons d pid) patch-deps)))
              deps)
            (for-each
              (lambda (fc)
                (let ((rel (and (pair? fc) (car fc))))
                  (if (tx-workspace-safe-rel-path? rel)
                    (set! patch-writes (cons (cons pid rel) patch-writes))
                    (set! unsafe-paths (cons rel unsafe-paths)))))
              ufs)))
        units)
      (let lp ((fs files) (i 0))
        (when (pair? fs)
          (let* ((fc  (car fs))
                 (rel (and (pair? fc) (car fc))))
            (if (tx-workspace-safe-rel-path? rel)
              (set! patch-writes (cons (cons (list 'file-write i) rel) patch-writes))
              (set! unsafe-paths (cons rel unsafe-paths))))
          (lp (cdr fs) (fx+ i 1)))))
    (if (pair? unsafe-paths)
      (values #f 'tx-unsafe-rel-path
              `((admitted? . #f)
                (reason . tx-unsafe-rel-path)
                (unsafe-paths . ,(reverse unsafe-paths))))
      (let-values (((dag-ok? cycs cfgs)
                    (ascent-verify-tx-dag-conflicts (reverse patch-deps) (reverse patch-writes))))
        (cond
         ((not (null? cycs))
          (values #f 'tx-patch-dag-cycle
                  `((admitted? . #f)
                    (reason . tx-patch-dag-cycle)
                    (cycles . ,cycs)
                    (conflicts . ,cfgs))))
         ((not (null? cfgs))
          (values #f 'tx-patch-write-conflict
                  `((admitted? . #f)
                    (reason . tx-patch-write-conflict)
                    (cycles . ,cycs)
                    (conflicts . ,cfgs))))
         (else
          (values #t 'tx-plan-admitted
                  `((admitted? . #t)
                    (ascent-engine . "gerbil-ascent-semi-naive")
                    (cycles . ())
                    (conflicts . ())))))))))

(def (run-triplane-epistemic-tx! parent-scope packstore (req-domain : :fixnum)
                                 (child-emmu-slot : :fixnum)
                                 (ws-root : :string)
                                 (question-tokens : :s32vector)
                                 (proposers : :list)
                                 evaluator
                                 (verifiers : :list)
                                 cdcl-store: (cstore (make-cdcl-clause-store))
                                 max-backtracks: (max-bt 4)
                                 child-ghost-sig: (gh16 (make-u8vector 16 77)))
  (let* ((ws (make-tx-workspace ws-root))
         (ctx `((parent-scope . ,parent-scope)
                (req-domain . ,req-domain)
                (question-tokens . ,question-tokens)
                (ws-root . ,ws-root)))
         (raw-cands (apply append (map (lambda (p) (.call p propose ctx)) proposers)))
         (eval-res (.call evaluator evaluate parent-scope req-domain question-tokens raw-cands))
         (probs (cdr (assq 'probs eval-res)))
         (ranked (let lp ((i 0) (ps probs) (acc '()))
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
         (parked? #f)
         (pack-put-stats #f)
         (pack-recall-stats #f)
         (attempts 0)
         (backtracks 0)
         (cdcl-skipped 0)
         (ascent-tx-rejected 0)
         (tx-checks-passed 0))
    (let lp ((order ranked))
      (if (null? order)
        `((verified? . #f)
          (winning-index . #f)
          (attempts . ,attempts)
          (backtracks . ,backtracks)
          (cdcl-skipped . ,cdcl-skipped)
          (ascent-tx-rejected . ,ascent-tx-rejected)
          (learned-tags . ,(cdcl-store-conflicts cstore))
          (pack-put-stats . ,pack-put-stats)
          (pack-recall-stats . ,pack-recall-stats)
          (tx-checks-passed . ,tx-checks-passed)
          (candidates . ,raw-cands))
        (let* ((idx (caar order))
               (cand (list-ref raw-cands idx))
               (tags (%cand-tags cand))
               (cur-conflicts (cdcl-store-conflicts cstore))
               (learned-before (length cur-conflicts)))
          (if (and (> learned-before 0)
                   (not (let chk ((ts tags))
                          (cond ((null? ts) #t)
                                ((memq (car ts) cur-conflicts) #f)
                                (else (chk (cdr ts)))))))
            (begin
              (set! cdcl-skipped (fx+ cdcl-skipped 1))
              (lp (cdr order)))
            (let-values (((plan-ok? plan-tag _plan-rep) (tx-plan-admit-with-ascent cand)))
              (if (not plan-ok?)
                (begin
                  ;; Fail-closed BEFORE touching disk or forking GPU scope
                  (set! ascent-tx-rejected (fx+ ascent-tx-rejected 1))
                  (cdcl-store-learn! cstore plan-tag)
                  (lp (cdr order)))
                (let* ((_ (set! attempts (fx+ attempts 1)))
                       (child (idwr-emmu-scope-fork parent-scope child-emmu-slot))
                       (ctoks (cdr (assq 'tokens cand)))
                       (_ (idwr-emmu-scope-publish! child (u8vector (bitwise-and (fx+ idx 1) #xff)) ctoks gh16 segment-role: 2))
                       (files (%cand-files cand)))
                  ;; Mutate workspace files atomically inside this speculative branch
                  (for-each (lambda (fc) (tx-workspace-write! ws (car fc) (cdr fc))) files)
                  ;; Run parallel Actor-Fanout formal verifiers against disk + child scope
                  (let-values (((all-ok? notes) (%parallel-verify-all verifiers child idx probs cand)))
                    (if all-ok?
                      (let* ((cm (tx-workspace-commit! ws))
                             (f-mut (cdr (assq 'files-mutated cm)))
                             (f-ex (cdr (assq 'files-digest-exact cm)))
                             (learned-after (length (cdcl-store-conflicts cstore)))
                             (admitted? (idwr-triplane-tx-admitted?
                                          1 1 0 1 0 f-mut f-ex learned-before learned-after)))
                        (unless admitted?
                          (error "REQ-IDWR-17 triplane commit contract violated" cm))
                        (set! tx-checks-passed (fx+ tx-checks-passed 1))
                        `((verified? . #t)
                          (winning-index . ,idx)
                          (winning-candidate . ,cand)
                          (winning-scope . ,child)
                          (verifier-notes . ,notes)
                          (attempts . ,attempts)
                          (backtracks . ,backtracks)
                          (cdcl-skipped . ,cdcl-skipped)
                          (ascent-tx-rejected . ,ascent-tx-rejected)
                          (learned-tags . ,(cdcl-store-conflicts cstore))
                          (pack-put-stats . ,pack-put-stats)
                          (pack-recall-stats . ,pack-recall-stats)
                          (tx-checks-passed . ,tx-checks-passed)
                          (workspace-commit . ,cm)
                          (evaluator-result . ,eval-res)
                          (candidates . ,raw-cands)))
                      ;; FAIL -> Tri-Plane Atomic Rollback:
                      ;;   1. Learn symbolic CDCL conflict tags
                      ;;   2. Rollback multi-file workspace bit-exactly
                      ;;   3. Release failed child scope, lazily park/repark parent in PackStore,
                      ;;      and zero-syscall recall parent via single-mmap PackStore!
                      (begin
                        (for-each (lambda (n)
                                    (unless (memq n '(clang-ws-clean cbmc-ws-proven sysml-ws-valid))
                                      (cdcl-store-learn! cstore n)))
                                  notes)
                        (let* ((rb (tx-workspace-rollback! ws))
                               (f-mut (cdr (assq 'files-mutated rb)))
                               (f-ex (cdr (assq 'files-digest-exact rb)))
                               (learned-after (length (cdcl-store-conflicts cstore))))
                          (idwr-emmu-scope-close! child)
                          (when (and (< backtracks max-bt) (not (null? (cdr order))))
                            (if (not parked?)
                              (begin
                                (set! pack-put-stats
                                  (idwr-emmu-scope-park-pack! parent-scope packstore verify-and-escape?: #t))
                                (unless pack-put-stats
                                  (error "PackStore lazy park failed"))
                                (set! parked? #t))
                              (unless (idwr-emmu-scope-repark-symbolic! parent-scope nvme-block-id: 1)
                                (error "Symbolic repark failed")))
                            (let ((rst (idwr-emmu-scope-recall-pack! parent-scope packstore req-domain)))
                              (unless rst
                                (error "PackStore zero-syscall recall failed"))
                              (set! pack-recall-stats rst)
                              (set! backtracks (fx+ backtracks 1))
                              (let* ((rsys (cdr (assq 'restore-syscalls rst)))
                                     (admitted? (idwr-triplane-tx-admitted?
                                                  0 0 rsys 1 0 f-mut f-ex learned-before learned-after)))
                                (unless admitted?
                                  (error "REQ-IDWR-17 triplane rollback contract violated" rb rst))
                                (set! tx-checks-passed (fx+ tx-checks-passed 1)))))
                          (lp (cdr order)))))))))))))))
