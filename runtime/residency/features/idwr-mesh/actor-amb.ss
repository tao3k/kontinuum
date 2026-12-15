;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil Actor-Fanout Parallel Mesh, First-Class Neuro-Symbolic `epistemic-amb`
;;; Continuations, `fast-rpc` `OP_IDWR_DECIDE` Wire Codec Bridge & Cross-Session
;;; Persistent `EMMU-MemTree` Journal (`runtime/residency/features/idwr-mesh/actor-amb.ss`, `REQ-IDWR-14`):
;;;
;;;   1. Actor-Fanout Multi-Core Mesh (`make-fanout-engine-mesh`): runs heterogeneous Proposer
;;;      & Verifier engines concurrently across Gambit Actor-Fanout OS cores (`-:pN`) with
;;;      100% deterministic roster-ordered merging (`REQ-IDWR-14`).
;;;   2. First-Class Scheme Neuro-Symbolic Continuations (`with-epistemic-amb`,
;;;      `epistemic-choose!`, `epistemic-fail!`): binds Gambit `call/cc` backtracking
;;;      directly to EMMU write-once Tier-3 Stratified Cartridge rewind (~55 ms) +
;;;      `:gerbil-ascent` CDCL conflict learning across arbitrarily nested choice points
;;;      within strictly O(1) GPU VRAM (`<= 2` live SSM slots).
;;;   3. `fast-rpc` `OP_IDWR_DECIDE` (`opcode 16`) 24-byte Binary Wire Codec Bridge:
;;;      directly encodes/decodes `EpistemicEngineMesh.` decisions for distributed actors.
;;;   4. Cross-Session Persistent `EMMU-MemTree` Journal (`memtree-journal-save!` /
;;;      `memtree-journal-load` / `memtree-journal-recall!`): atomic content-integrity
;;;      S-expression persistence feeding `:gerbil-ascent` transitive DRed compilation.

(import (only-in :clan/poo/object .o .@ .call .has? force-object)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-string)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-decode
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export make-fanout-engine-mesh
        make-epistemic-amb-ctx
        epistemic-amb-stats
        epistemic-choose!
        epistemic-fail!
        with-epistemic-amb
        idwr-mesh-result->fast-rpc-frame
        decode-idwr-mesh-fast-rpc
        memtree-journal-save!
        memtree-journal-load
        memtree-journal-cleanup-fault-count
        reset-memtree-journal-cleanup-fault-count!
        memtree-journal-recall!)

;;; =========================================================================
;;; 1. Actor-Fanout Multi-Core Parallel Mesh Constructor (`REQ-IDWR-14`)
;;; =========================================================================
(def (make-fanout-engine-mesh engs
                           weaver-domain:       (dom : :fixnum := 42)
                           child-emmu-slot:     (cslot : :fixnum := 1)
                           max-ssm-slots:       (mssm : :fixnum := 2)
                           max-backtracks:      (mbt : :fixnum := 3)
                           park-cartridge-path: (cpath : :string := (runtime-scratch-path "kont_fanout_mesh_parent.emmu")))
  (let ((n-w (max 1 (length engs))))
    (unless (idwr-fanout-amb-admitted? n-w 1 1 mssm mssm 1)
      (error "REQ-IDWR-14 violated in make-fanout-engine-mesh" n-w mssm))
    (let ((m (.o (:: @ EpistemicEngineMesh.)
                 engines:             engs
                 weaver-domain:       dom
                 child-emmu-slot:     cslot
                 max-ssm-slots:       mssm
                 max-backtracks:      mbt
                 parallel-fanout?:       #t
                 park-cartridge-path: cpath)))
      (force-object m)
      m)))

;;; =========================================================================
;;; 2. First-Class Scheme Neuro-Symbolic `epistemic-amb` Continuations (`call/cc`)
;;; =========================================================================
;; Internal helper: slice candidate `idx` from flat `s32vector`.
(def (%amb-slice-cand (cand-flat : :s32vector) (cand-lens : :u32vector) (idx : :fixnum)) => :s32vector
  (let ((off (let lp ((i 0) (acc 0))
               (if (fx= i idx) acc (lp (fx+ i 1) (fx+ acc (u32vector-ref cand-lens i))))))
        (len (u32vector-ref cand-lens idx)))
    (let ((out (make-s32vector len 0)))
      (do ((j 0 (fx+ j 1))) ((fx= j len) out)
        (s32vector-set! out j (s32vector-ref cand-flat (fx+ off j)))))))

(def (%amb-concat-s32 (a : :s32vector) (b : :s32vector)) => :s32vector
  (let* ((na (s32vector-length a)) (nb (s32vector-length b))
         (out (make-s32vector (fx+ na nb) 0)))
    (do ((i 0 (fx+ i 1))) ((fx= i na)) (s32vector-set! out i (s32vector-ref a i)))
    (do ((j 0 (fx+ j 1))) ((fx= j nb) out) (s32vector-set! out (fx+ na j) (s32vector-ref b j)))))

(def (%amb-sort-desc (probs : :f32vector) (idxs : :list)) => :list
  (def (ins i sorted)
    (if (null? sorted) (list i)
      (if (> (f32vector-ref probs i) (f32vector-ref probs (car sorted)))
        (cons i sorted)
        (cons (car sorted) (ins i (cdr sorted))))))
  (let lp ((xs idxs) (acc '()))
    (if (null? xs) acc (lp (cdr xs) (ins (car xs) acc)))))

;; Mutable neuro-symbolic amb context:
;;   vector: #(fail-stack clause-store weaver-domain max-ssm-slots
;;             depth backtracks cdcl-skipped live-committed-child cart-paths)
(def (make-epistemic-amb-ctx weaver-domain: (dom : :fixnum := 42)
                             max-ssm-slots: (mssm : :fixnum := 2)
                             clause-store:  (cstore #f))
  (unless (idwr-fanout-amb-admitted? 1 1 1 mssm mssm 1)
    (error "REQ-IDWR-14 violated: max-ssm-slots must stay <= 2" mssm))
  (vector '()
          (or cstore (make-cdcl-clause-store))
          dom
          mssm
          0   ;; active nesting depth
          0   ;; total backtracks (Scheme + GPU rewinds)
          0   ;; total CDCL-skipped siblings
          #f  ;; committed child scope (at most 1 -> live_ssm <= 2!)
          '())) ;; cartridge files to clean on exit

(def (epistemic-amb-stats ctx)
  `((depth          . ,(vector-ref ctx 4))
    (backtracks     . ,(vector-ref ctx 5))
    (cdcl-skipped   . ,(vector-ref ctx 6))
    (learned-tags   . ,(cdcl-store-conflicts (vector-ref ctx 1)))
    (max-ssm-slots  . ,(vector-ref ctx 3))))

(def (%amb-cleanup-carts! ctx)
  (for-each (lambda (p) (when (host-storage-file-exists? p) (host-storage-delete-file p))) (vector-ref ctx 8))
  (vector-set! ctx 8 '()))

;; Fail the current neuro-symbolic branch: learns optional `conflict-tag` into the live
;; `:gerbil-ascent` CDCL store, then invokes the top captured Gambit `call/cc` continuation
;; (rewinding BOTH Scheme stack AND EMMU GPU Tier-3 Cartridge state automatically!).
(def (epistemic-fail! ctx (conflict-tag #f))
  (when conflict-tag
    (cdcl-store-learn! (vector-ref ctx 1) conflict-tag))
  (let ((stk (vector-ref ctx 0)))
    (if (null? stk)
      (begin
        (%amb-cleanup-carts! ctx)
        (error "epistemic-amb: all neuro-symbolic search branches exhausted" conflict-tag))
      (let ((top-fail-k (car stk)))
        (vector-set! ctx 0 (cdr stk))
        (top-fail-k conflict-tag)))))

;; Neuro-symbolic nondeterministic choice operator (`call/cc` + EMMU ForkStar + Tier-3 Cartridge + CDCL):
;;   - `commit-scope?: #t` (outer depth): forks & publishes CoW child scope (`live_ssm = 2`), returns
;;     `((idx . ci) (scope . child) (prob . p) (gpu-calls . g))`. On backtrack, closes failed child,
;;     parks parent once to write-once Tier-3 cartridge, recalls parent in ~55 ms, CDCL-skips doomed
;;     siblings, and resumes the captured continuation with the next candidate!
;;   - `commit-scope?: #f` (nested depth 2..32): Zero-SSM-Clone ForkStar speculative choice (`0` extra
;;     SSM slots -> `live_ssm <= 2` strictly!). Returns `((idx . ci) (scope . parent-scope) (prob . p))`.
;;     If exhausted, automatically cascades `epistemic-fail!` to outer depth's continuation!
(def (epistemic-choose! ctx parent-scope q-tokens cand-flat cand-lens num-cands
                        child-ghost:    (ghost #f)
                        child-slot:     (cslot : :fixnum := 1)
                        commit-scope?:  (commit? : :boolean := #t)
                        use-gpu-rank?:  (gpu-rank? : :boolean := #t)
                        pruner:         (pruner #f)
                        cart-path:      (cpath : :string := (runtime-scratch-path "kont_amb_parent.emmu")))
  (let* ((dom      (vector-ref ctx 2))
         (max-ssm  (vector-ref ctx 3))
         (cur-dep  (fx+ (vector-ref ctx 4) 1))
         (live-ssm (if (or commit? (vector-ref ctx 7)) 2 1)))
    (unless (idwr-fanout-amb-admitted? 1 1 cur-dep live-ssm max-ssm 1)
      (error "REQ-IDWR-14 violated in epistemic-choose!" cur-dep live-ssm max-ssm))
    (when (and commit? (vector-ref ctx 7))
      (error "REQ-IDWR-14: nested commit-scope?: #t would exceed O(1) <= 2 live SSM slots; use commit-scope?: #f for nested choices"))
    (let* ((init-idxs (let lp ((i 0) (acc '())) (if (fx= i num-cands) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
           (dummy-prov (make-vector num-cands '()))
           (surv-idxs (if pruner
                        (let-values (((sv _lg) (.call pruner prune-candidates init-idxs dummy-prov '())))
                          sv)
                        init-idxs)))
      (when (null? surv-idxs)
        (epistemic-fail! ctx 'amb-empty-pruned))
      (let* ((probs (make-f32vector num-cands (/ 1.0 (max 1 num-cands))))
             (gcalls
              (if (and gpu-rank? (fx>= (length surv-idxs) 2))
                (let-values (((ok? ps _m _st)
                              (idwr-emmu-scope-decide! parent-scope dom q-tokens
                                                       cand-flat cand-lens num-cands)))
                  (unless ok? (error "epistemic-choose!: ForkStar decide failed"))
                  (do ((i 0 (fx+ i 1))) ((fx= i num-cands))
                    (f32vector-set! probs i (f32vector-ref ps i)))
                  1)
                (begin
                  (when (fx= (length surv-idxs) 1)
                    (f32vector-set! probs (car surv-idxs) 1.0))
                  0)))
             (ranked (%amb-sort-desc probs surv-idxs)))
        (when commit?
          (vector-set! ctx 8 (cons cpath (vector-ref ctx 8))))
        ;; Capture continuation `return-k` at this choice point!
        (call/cc
          (lambda (return-k)
            (let ((rem-box     (make-atomic-box ranked))
                  (sealed-box  (make-atomic-box #f))
                  (parked-box  (make-atomic-box #f))
                  (active-ch   (make-atomic-box #f)))
              (def (try-next!)
                ;; Re-filter remaining candidates through `:gerbil-ascent` CDCL pruner!
                (let ((popped
                       (let lp ()
                         (let* ((cur-rem (atomic-box-ref rem-box))
                                (filtered
                                 (if (and pruner (pair? cur-rem))
                                   (let-values (((sv _lg) (.call pruner prune-candidates cur-rem dummy-prov '())))
                                     (let ((sk (fx- (length cur-rem) (length sv))))
                                       (when (fx> sk 0)
                                         (vector-set! ctx 6 (fx+ (vector-ref ctx 6) sk))))
                                     sv)
                                   cur-rem))
                                (next-rem (if (pair? filtered) (cdr filtered) '())))
                           (if (eq? (atomic-box-compare-and-swap! rem-box cur-rem next-rem (memory-order acquire-release)) cur-rem)
                             (if (pair? filtered) (car filtered) #f)
                             (lp))))))
                  (if (not popped)
                    (begin
                      (vector-set! ctx 4 (fx- cur-dep 1))
                      (epistemic-fail! ctx #f))
                    (let ((ci popped))
                      ;; If outer commit-scope was previously parked on failure, recall parent in ~55 ms!
                      (when (and commit? (atomic-box-ref parked-box))
                        (unless (idwr-emmu-scope-recall-cartridge! parent-scope dom cpath)
                          (error "epistemic-choose!: Tier-3 Cartridge recall failed" cpath))
                        (atomic-box-set! parked-box #f))
                      (let ((chosen-scope
                             (if commit?
                               (let* ((ch    (idwr-emmu-scope-fork parent-scope cslot))
                                      (ctoks (%amb-slice-cand cand-flat cand-lens ci))
                                      (delta (%amb-concat-s32 q-tokens ctoks))
                                      (sig   (string->bytes (string-append "amb-c-" (number->string ci)))))
                                 (unless (idwr-emmu-scope-publish! ch sig delta ghost segment-role: 2)
                                   (idwr-emmu-scope-close! ch)
                                   (error "epistemic-choose!: child CoW publish failed" ci))
                                 (atomic-box-set! active-ch ch)
                                 (vector-set! ctx 7 ch)
                                 ch)
                               parent-scope)))
                        ;; Push backtracking continuation onto `ctx`'s fail-stack!
                        (vector-set! ctx 4 cur-dep)
                        (vector-set! ctx 0
                          (cons
                            (lambda (_conflict)
                              (vector-set! ctx 5 (fx+ (vector-ref ctx 5) 1))
                              (when commit?
                                (let ((ch (atomic-box-ref active-ch)))
                                  (when ch
                                    (idwr-emmu-scope-close! ch)
                                    (atomic-box-set! active-ch #f)
                                    (vector-set! ctx 7 #f)))
                                ;; Lazy on-failure write-once Tier-3 park / < 1 us symbolic repark!
                                (when (pair? (atomic-box-ref rem-box))
                                  (if (atomic-box-ref sealed-box)
                                    (unless (idwr-emmu-scope-repark-symbolic! parent-scope)
                                      (error "epistemic-choose!: symbolic repark failed"))
                                    (begin
                                      (unless (idwr-emmu-scope-park-cartridge! parent-scope cpath verify-and-escape?: #t)
                                        (error "epistemic-choose!: Tier-3 park failed" cpath))
                                      (atomic-box-set! sealed-box #t)))
                                  (atomic-box-set! parked-box #t)))
                              (try-next!))
                            (vector-ref ctx 0)))
                        (return-k `((idx       . ,ci)
                                    (scope     . ,chosen-scope)
                                    (prob      . ,(f32vector-ref probs ci))
                                    (gpu-calls . ,gcalls))))))))
              (try-next!))))))))

(defrule (with-epistemic-amb (ctx opts ...) body ...)
  (let ((ctx (make-epistemic-amb-ctx opts ...)))
    (try
      body ...
      (finally (%amb-cleanup-carts! ctx)))))

;;; =========================================================================
;;; 3. `fast-rpc` `OP_IDWR_DECIDE` (`opcode 16`) 24-Byte Wire Codec Bridge
;;; =========================================================================
(def (%u8->u64-be (b : :u8vector) (off : :fixnum))
  (let loop ((i 0) (acc 0))
    (if (fx= i 8)
      acc
      (loop (fx+ i 1) (+ (* acc 256) (u8vector-ref b (fx+ off i)))))))

(def (idwr-mesh-result->fast-rpc-frame (actor-name : :string) parent-scope mesh-res
                                       (num-options : :fixnum)
                                       profile-slot: (pslot : :fixnum := 0)
                                       seqno:        (seqno : :fixnum := 1))
  (let* ((hspine   (idwr-emmu-scope-h-spine parent-scope))
         (s-digest (%u8->u64-be hspine 0))
         (witness  (%u8->u64-be hspine 8))
         (win-idx  (max 0 (cdr (assq 'winning-idx mesh-res))))
         (conf-m   (if (cdr (assq 'verified? mesh-res)) 1000 0)))
    (encode-fast-rpc-idwr-decide actor-name s-digest witness num-options win-idx conf-m pslot
                                 seqno +frpc-flag-reply+)))

(def (decode-idwr-mesh-fast-rpc (peer-did : :string) framed-pair)
  ;; `framed-pair` is `(cons 'framed u8vector)` where bytes 0..3 are 4-byte length prefix.
  (let* ((raw  (cdr framed-pair))
         (blen (fx- (u8vector-length raw) 4)))
    (let-values (((aname msg) (decode-fast-rpc-body peer-did raw blen 4)))
      (let ((p (fast-rpc-payload msg)))
        `((actor-name   . ,aname)
          (peer-did     . ,(fast-rpc-peer-did msg))
          (opcode       . ,(fast-rpc-opcode msg))
          (seqno        . ,(fast-rpc-seqno msg))
          (state-digest . ,(idwr-rpc-state-digest p))
          (witness-u64  . ,(idwr-rpc-witness-u64 p))
          (num-options  . ,(idwr-rpc-num-options p))
          (chosen-slot  . ,(idwr-rpc-chosen-slot p))
          (conf-milli   . ,(idwr-rpc-conf-milli p))
          (profile-slot . ,(idwr-rpc-profile-slot p)))))))

;;; =========================================================================
;;; 4. Cross-Session Persistent `EMMU-MemTree` Journal (Atomic + Integrity Hash)
;;; =========================================================================
(def (%fnv1a-str (s : :string)) (fnv64-string s))

(def (%payload->canonical-str payload)
  (call-with-output-string (lambda (p) (write payload p))))

(def %memtree-tmp-seq (make-atomic-fxbox 0))
(def %memtree-journal-cleanup-faults (make-atomic-fxbox 0))

(def (memtree-journal-cleanup-fault-count) => :fixnum
  (atomic-fxbox-ref %memtree-journal-cleanup-faults (memory-order acquire)))

(def (reset-memtree-journal-cleanup-fault-count!) => :void
  (atomic-fxbox-set! %memtree-journal-cleanup-faults 0 (memory-order release))
  (void))

(def (%next-memtree-tmp-path path)
  (let ((seq (fx+ 1 (atomic-fxbox+/fetch! %memtree-tmp-seq 1 (memory-order acquire-release)))))
    (string-append path ".mt."
                   (number->string (host-process-current-pid)) "."
                   (number->string seq) ".tmp")))

(def (%exact-int-range? x lo hi)
  (and (integer? x) (exact? x) (>= x lo) (<= x hi)))

(def (%valid-u32-list? xs)
  (and (list? xs) (andmap (lambda (v) (%exact-int-range? v 0 #xffffffff)) xs)))

(def (%valid-s32-list? xs)
  (and (list? xs) (andmap (lambda (v) (%exact-int-range? v -2147483648 2147483647)) xs)))

(def (%valid-nonneg-int-list? xs)
  (and (list? xs) (andmap (lambda (v) (%exact-int-range? v 0 #x7fffffff)) xs)))

(def (%valid-int-pair-list? xs)
  (and (list? xs)
       (andmap (lambda (e)
                 (and (pair? e)
                      (%exact-int-range? (car e) 0 #x7fffffff)
                      (%exact-int-range? (cdr e) 0 #x7fffffff)))
               xs)))

(def (%alist-ref-checked alist key)
  (let ((p (and (list? alist) (andmap pair? alist) (assq key alist))))
    (if p (cdr p) (error "memtree-journal-load: missing required field (fail-closed)" key))))

(def (memtree-journal-save! (path : :string)
                            (node-domains : :u32vector)
                            (retracted-ids : :list)
                            (derivation-edges : :list)
                            (delegations : :list)
                            (opt0-absent : :s32vector)
                            (meta-u32 : :u32vector)
                            (lbl-flat : :s32vector)
                            (num-nodes : :fixnum)) => :boolean
  (unless (and (string? path) (> (string-length path) 0))
    (error "memtree-journal-save!: invalid empty path" path))
  (let* ((payload `((version          . 1)
                    (num-nodes        . ,num-nodes)
                    (node-domains     . ,(u32vector->list node-domains))
                    (retracted-ids    . ,retracted-ids)
                    (derivation-edges . ,derivation-edges)
                    (delegations      . ,delegations)
                    (opt0-absent      . ,(s32vector->list opt0-absent))
                    (meta-u32         . ,(u32vector->list meta-u32))
                    (lbl-flat         . ,(s32vector->list lbl-flat))))
         (digest  (%fnv1a-str (%payload->canonical-str payload)))
         (tmp     (%next-memtree-tmp-path path))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (port)
          (write `((fnv1a-64 . ,digest) (payload . ,payload)) port)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      #t
      (finally
        (when (and (not renamed?) (host-storage-file-exists? tmp))
          (with-catch
            (lambda (e)
              (atomic-fxbox-fetch-add! %memtree-journal-cleanup-faults 1 (memory-order acquire-release))
              (display "[actor-amb] memtree journal tmp delete fault: " (host-console-error-port))
              (display-exception e (host-console-error-port))
              (void))
            (lambda () (host-storage-delete-file tmp))))))))

(def (memtree-journal-load (path : :string))
  ;; Fail-closed structural schema, bounds & FNV-1a integrity validator
  ;; (`ADR-0177`, `REQ-JPROTO-94`): rejects malformed S-exprs, non-v1 versions,
  ;; out-of-range vector elements, or `node-domains`/`num-nodes` mismatches
  ;; BEFORE vector allocation.
  (unless (and (string? path) (> (string-length path) 0) (host-storage-file-exists? path))
    (error "memtree-journal-load: missing journal path (fail-closed)" path))
  (let ((rec (with-catch
               (lambda (e) (error "memtree-journal-load: unreadable journal (fail-closed)" path e))
               (lambda () (host-storage-call-with-input-file path read)))))
    (unless (and (list? rec) (andmap pair? rec))
      (error "memtree-journal-load: invalid top-level journal envelope (fail-closed)"))
    (let ((stored  (%alist-ref-checked rec 'fnv1a-64))
          (payload (%alist-ref-checked rec 'payload)))
      (unless (and (%exact-int-range? stored 0 #xffffffffffffffff)
                   (list? payload) (andmap pair? payload))
        (error "memtree-journal-load: malformed digest or payload envelope (fail-closed)"))
      (let ((actual (%fnv1a-str (%payload->canonical-str payload))))
        (unless (= stored actual)
          (error "memtree-journal-load: integrity digest mismatch (fail-closed)" stored actual))
        (let ((ver   (%alist-ref-checked payload 'version))
              (nn    (%alist-ref-checked payload 'num-nodes))
              (ndoms (%alist-ref-checked payload 'node-domains))
              (rets  (%alist-ref-checked payload 'retracted-ids))
              (edges (%alist-ref-checked payload 'derivation-edges))
              (dels  (%alist-ref-checked payload 'delegations))
              (opt0  (%alist-ref-checked payload 'opt0-absent))
              (meta  (%alist-ref-checked payload 'meta-u32))
              (lbl   (%alist-ref-checked payload 'lbl-flat)))
          (unless (and (equal? ver 1)
                       (%exact-int-range? nn 0 65536)
                       (%valid-u32-list? ndoms)
                       (= (length ndoms) nn)
                       (%valid-nonneg-int-list? rets)
                       (%valid-int-pair-list? edges)
                       (%valid-int-pair-list? dels)
                       (%valid-s32-list? opt0)
                       (%valid-u32-list? meta)
                       (%valid-s32-list? lbl))
            (error "memtree-journal-load: payload schema/bounds validation failed (fail-closed)"
                   ver nn))
          `((num-nodes        . ,nn)
            (node-domains     . ,(list->u32vector ndoms))
            (retracted-ids    . ,rets)
            (derivation-edges . ,edges)
            (delegations      . ,dels)
            (opt0-absent      . ,(list->s32vector opt0))
            (meta-u32         . ,(list->u32vector meta))
            (lbl-flat         . ,(list->s32vector lbl))
            (fnv1a-64         . ,actual)))))))

(def (memtree-journal-recall! query-scope (req-domain : :fixnum) (q-tokens : :s32vector)
                              (journal-path : :string)
                              extra-retracted: (extra-ret : :list := '()))
  (let* ((j (memtree-journal-load journal-path))
         (all-ret (append (cdr (assq 'retracted-ids j)) extra-ret)))
    (let-values (((guard-u32 t-cnt _auths)
                  (ascent-compile-memtree-guards
                    (cdr (assq 'node-domains j))
                    all-ret
                    (cdr (assq 'derivation-edges j))
                    (cdr (assq 'delegations j))
                    req-domain)))
      (let ((res (idwr-emmu-memtree-recall!
                   query-scope req-domain q-tokens
                   (cdr (assq 'opt0-absent j))
                   (cdr (assq 'meta-u32 j))
                   guard-u32
                   (cdr (assq 'lbl-flat j))
                   (cdr (assq 'num-nodes j)))))
        (cons (cons 'ascent-tainted t-cnt) res)))))
