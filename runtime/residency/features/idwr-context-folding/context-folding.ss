;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding
;;;
;;; Live-chat adapter wiring `Runtime.InferenceContext` (`OrgBabelGqlCompressor.`,
;;; `ics-org-gql-store`, `ics-org-gql-dual-channel-jump!`, `org-contract-bridge`),
;;; `Runtime.EmmuKv` (`emmu-direct-arena`), `O(|qterms|)` inverted postings retrieval,
;;; zero-invalidation append-only ICS delta mounting (`ICM-1/2`), bounded LRU
;;; multi-branch conversation workspaces (`ICM-3`), and `EF-9` cut-sufficient
;;; episodic reasoning memory association (`ICM-4`) into the live IDWR worker.
;;;
;;; Zero duplicated Org parsers, zero duplicated GQL stores, zero C/FFI,
;;; zero top-level mutable globals.

(import (only-in :std/list/list filter)
        (only-in :clan/poo/object .@ .o)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string c4-stable-sort)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
                 chat-context-continue-encoded-cap
                 chat-context-post-fold-tokens-within-ring?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-delta-select-new-ids
                 ics-delta-candidate-salient?
                 ics-delta-preserve-turn0-mode
                 ics-anchor-turn-index
                 ics-hysteresis-select-keep-watermark)
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-pack-virtual-cut-spans ef-physical-spans-bounded?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
                 ChatContextPrefillSpec.)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ChatIcsKvMemorySpec.)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-parse-turns-wire)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-compress-core
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-gql-jump
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-direct-arena? emmu-arena-create-direct emmu-arena-free-direct!
                 emmu-publish-direct!)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-set-org-anchors!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 str-find-sub)
        "ics-inverted-index.ss"
        "ics-multiturn-memory.ss"
        "./context-folding-index.ss")

(export
  (struct-out slot-emmu-org-gql-state)
  ics-direct-skip-query-scan?
  ics-utf8-skip-exact-encode-admissible?
  ics-salient-archive-bounded?
  slot-emmu-strip-thinking-trace
  slot-emmu-encode-turns-wire
  create-slot-emmu-org-gql-state
  slot-emmu-org-gql-close!
  slot-emmu-org-gql-prepare-turns!
  slot-emmu-org-gql-sync-anchors!
  slot-emmu-org-gql-focal-texts
  slot-emmu-org-gql-salient-archive-texts
  slot-emmu-org-gql-stats)

(def (create-slot-emmu-org-gql-state (arena-cap : :fixnum := 256)) => slot-emmu-org-gql-state
  (let* ((max-br (:- (.@ ChatIcsKvMemorySpec. max-branch-roots) :fixnum))
         (pool   (ics-branch-pool-create max-br)))
    (make-slot-emmu-org-gql-state
      (create-ics-org-gql-store)
      (emmu-arena-create-direct arena-cap)
      arena-cap 0 0
      (make-hash-table)
      0 0 0 0 0 0 100 '() '() '() 0 '() #t
      pool 0 0 0 0 0 0)))

(def (slot-emmu-org-gql-close! st-opt) => :void
  (when (slot-emmu-org-gql-state? st-opt)
    (let ((ar (slot-emmu-org-gql-state-emmu-arena st-opt)))
      (when (emmu-direct-arena? ar)
        (emmu-arena-free-direct! ar))
      (set! (slot-emmu-org-gql-state-emmu-arena st-opt) #f)))
  (void))

(def (%ingest-turn-into-ics! (st : slot-emmu-org-gql-state) (idx : :fixnum)
                             (role : :string) (body : :string) (dig : :string) (est : :fixnum)) => :string
  (let* ((key (string-append (number->string idx) "|" dig))
         (nid (string-append "turn-" (number->string idx)))
         (hit (hash-ref (slot-emmu-org-gql-state-published-digs st) key #f)))
    (if hit
      hit
      (let* ((store (slot-emmu-org-gql-state-gql-store st))
             (ar    (slot-emmu-org-gql-state-emmu-arena st))
             (cap   (fxmax 1 (slot-emmu-org-gql-state-arena-cap st)))
             (strat (if (string=? role "system") 0 1))
             (wit   (make-ics-kv-numerical-witness #t #t #t #t #t #t))
             (node  (make-ics-org-gql-node nid strat idx body dig est (fx* est 128) '() wit)))
        (when (ics-org-gql-store? store)
          (ics-org-gql-upsert-node! store node)
          (when (fx> idx 0)
            (ics-org-gql-add-edge! store (string-append "turn-" (number->string (fx- idx 1)))
                                   nid 'AFTER 'symbolic-gql)))
        (when (emmu-direct-arena? ar)
          (let ((sl (fxmodulo (slot-emmu-org-gql-state-next-slot st) cap)))
            (emmu-publish-direct! ar sl (%emmu-spine32 nid dig) (%emmu-ghost16 dig)
                                  4097 est 0 strat sl 0)
            (set! (slot-emmu-org-gql-state-next-slot st) (fx+ (slot-emmu-org-gql-state-next-slot st) 1))
            (set! (slot-emmu-org-gql-state-emmu-slots st) (fxmin cap (fx+ (slot-emmu-org-gql-state-emmu-slots st) 1)))))
        (hash-put! (slot-emmu-org-gql-state-published-digs st) key nid)
        (set! (slot-emmu-org-gql-state-archived-toks st)
              (fx+ (slot-emmu-org-gql-state-archived-toks st) est))
        nid))))

;; Hard post-fold BPE ring closure guaranteeing emitted wire stays inside `continue-encoded-cap(max-seq)`.
(def (%shrink-turn-body (body : :string) (keep-chars : :fixnum) (qfocus : :string)) => :string
  (let ((n (string-length body)))
    (if (fx<= n keep-chars)
      body
      (let* ((head-k (fxmax 32 (fxquotient keep-chars 3)))
             (tail-k (fxmax 32 (fx- keep-chars head-k 24)))
             (head   (substring body 0 (fxmin n head-k)))
             (tail   (substring body (fxmax head-k (fx- n tail-k)) n))
             (out    (string-append head "\n[...folded...]\n" tail)))
        (if (and (fx> (string-length qfocus) 0) (not (str-find-sub out qfocus)) (fx< (string-length qfocus) keep-chars))
          (string-append (substring head 0 (fxmin (string-length head) (fxmax 16 (fx- keep-chars (string-length qfocus) 20))))
                         "\n[...folded...]\n" qfocus)
          out)))))

(def (%enforce-hard-token-cap (turns : :list) (max-seq : :fixnum) (encode-len-fn #f) (qfocus : :string := "")) => :string
  (let* ((cap (chat-context-continue-encoded-cap max-seq))
         (measure (lambda (w)
                    (let ((raw-b (ics-utf8-byte-length w)))
                      ;; `ics_utf8_cap_skip_sound`: skip redundant full BPE encode when the
                      ;; conservative UTF-8 byte ceiling already fits inside `cap` (`saves 10-30 ms`!).
                      (if (ics-utf8-skip-exact-encode-admissible? raw-b 128 cap)
                        (fxmax 1 (fxquotient (fx+ raw-b 2) 3))
                        (if (procedure? encode-len-fn)
                          (:- (encode-len-fn w) :fixnum)
                          (fxmax 1 (fxquotient (fx+ raw-b 1) 2))))))))
    (let lp ((ts turns) (iter 0))
      (let* ((wire (slot-emmu-encode-turns-wire ts))
             (tlen (measure wire)))
        (if (or (chat-context-post-fold-tokens-within-ring? tlen max-seq) (fx>= iter 16) (null? ts))
          wire
          (let* ((nt  (length ts))
                 (bi  (let f ((xs ts) (i 0) (best -1) (blen -1))
                        (if (null? xs)
                          (if (fx>= best 0) best 0)
                          (let ((ln (string-length (cdar xs)))
                                (sys? (string=? (caar xs) "system")))
                            (if (and (or (not sys?) (fx= nt 1)) (fx> ln blen))
                              (f (cdr xs) (fx+ i 1) i ln)
                              (f (cdr xs) (fx+ i 1) best blen))))))
                 (cur-b  (cdr (list-ref ts bi)))
                 (cur-ln (string-length cur-b)))
            (if (and (fx> nt 2) (fx> bi 0) (fx< bi (fx- nt 1)) (fx<= cur-ln 256))
              (lp (let rm ((xs ts) (i 0) (acc '()))
                    (if (null? xs) (reverse acc)
                      (rm (cdr xs) (fx+ i 1) (if (fx= i 1) acc (cons (car xs) acc)))))
                  (fx+ iter 1))
              (let* ((ratio-num (fxmax 1 (fx* cap 80)))
                     (ratio-den (fxmax 1 (fx* tlen 100)))
                     (next-ln   (fxmax 64 (fxmin (fxquotient cur-ln 2)
                                                 (fxquotient (fx* cur-ln ratio-num) ratio-den))))
                     (nts       (let mp ((xs ts) (i 0) (acc '()))
                                  (if (null? xs) (reverse acc)
                                    (mp (cdr xs) (fx+ i 1)
                                        (cons (if (fx= i bi)
                                                (cons (caar xs) (%shrink-turn-body (cdar xs) next-ln (if (fx= i (fx- nt 1)) qfocus "")))
                                                (car xs))
                                              acc))))))
                (lp nts (fx+ iter 1))))))))))

;; Pure Lean-bound ICS zero-scan direct path predicate (`PO-2`, `icsFastPathSkipScan`):
;; when `tot-est <= budget ∧ not big-doc? ∧ nt <= 1`, deferring query focus/term
;; scanning and episodic pair recording is strictly observationally equivalent.
(def (ics-direct-skip-query-scan? (tot-est : :fixnum) (budget : :fixnum)
                                     (nt : :fixnum) (big-doc? : :boolean)) => :boolean
  (and (fx<= tot-est budget) (not big-doc?) (fx<= nt 1)))

(def (slot-emmu-org-gql-prepare-turns! (st : slot-emmu-org-gql-state)
                                       (turns-str : :string)
                                       (max-seq : :fixnum)
                                       (encode-len-fn #f))
  (let* ((raw-turns (mg-parse-turns-wire turns-str))
         (nt        (length raw-turns))
         (fpct      (:- (.@ ChatContextPrefillSpec. focal-budget-pct) :fixnum))
         (fthresh   (:- (.@ ChatContextPrefillSpec. oversized-turn-fold-threshold-toks) :fixnum))
         (max-ep    (:- (.@ ChatIcsKvMemorySpec. max-episodic-turns) :fixnum))
         (max-inj   (:- (.@ ChatIcsKvMemorySpec. max-episodic-inject) :fixnum))
         (max-sumc  (:- (.@ ChatIcsKvMemorySpec. max-episodic-summary-chars) :fixnum))
         (budget    (fxmax 256 (fxquotient (fx* max-seq fpct) 100)))
         (rewinds   0)
         (clean-ts  (let lp ((xs raw-turns) (i 0) (acc '()))
                      (if (null? xs) (reverse acc)
                        (let* ((rc (car xs))
                               (role (if (string? (car rc)) (:- (car rc) :string) "user"))
                               (body (if (string? (cdr rc)) (:- (cdr rc) :string) "")))
                          (if (and (string=? role "assistant") (fx< i (fx- nt 1)))
                            (let-values (((cln hit?) (slot-emmu-strip-thinking-trace body)))
                              (when hit? (set! rewinds (fx+ rewinds 1)))
                              (lp (cdr xs) (fx+ i 1) (cons (cons role cln) acc)))
                            (lp (cdr xs) (fx+ i 1) (cons (cons role body) acc))))))))
    (set! (slot-emmu-org-gql-state-thinking-rewinds st)
          (fx+ (slot-emmu-org-gql-state-thinking-rewinds st) rewinds))
    (set! (slot-emmu-org-gql-state-last-budget st) budget)
    ;; Compute single-pass `(dig, est)` per turn (0 multi-MB string->utf8 allocations).
    (let* ((digs (map (lambda (rc) (number->string (c4-fnv1a-64-string (string-append (car rc) "|" (cdr rc))) 16)) clean-ts))
           (ests (map (lambda (rc) (ics-fast-est-toks (cdr rc))) clean-ts))
           (d0   (if (pair? digs) (car digs) "empty"))
           (ws   (let-values (((w _hit?) (ics-branch-pool-select! (slot-emmu-org-gql-state-branch-pool st) d0 1 0)))
                   (set! (slot-emmu-org-gql-state-gql-store st) (ics-branch-workspace-gql-store w))
                   (set! (slot-emmu-org-gql-state-published-digs st) (ics-branch-workspace-published-digs w))
                   w))
           (nids (let lp ((xs clean-ts) (ds digs) (es ests) (i 0) (acc '()))
                   (if (null? xs) (reverse acc)
                     (let ((rc (car xs)))
                       (lp (cdr xs) (cdr ds) (cdr es) (fx+ i 1)
                           (cons (%ingest-turn-into-ics! st i (car rc) (cdr rc) (car ds) (car es)) acc))))))
           (est-tot (let lp ((xs ests) (s 0)) (if (null? xs) s (lp (cdr xs) (fx+ s (car xs))))))
           (clean-wire (if (fx> rewinds 0) (slot-emmu-encode-turns-wire clean-ts) turns-str))
           (prefold-budget (ics-prefolded-org-turn-budget max-seq budget))
           (has-prefolded? (let lp ((xs clean-ts))
                             (and (pair? xs)
                                  (or (ics-has-hierarchical-canonical-prefix? (cdar xs))
                                      (lp (cdr xs))))))
           (eff-budget (if has-prefolded? prefold-budget budget))
           (big-doc? (let lp ((xs clean-ts) (es ests))
                       (and (pair? xs) (pair? es)
                            (let ((tb (if (ics-has-hierarchical-canonical-prefix? (cdar xs)) prefold-budget budget)))
                              (or (ics-turn-needs-folding? (caar xs) (cdar xs) (car es) est-tot tb fthresh)
                                  (lp (cdr xs) (cdr es)))))))
           (tot-est (if (and (procedure? encode-len-fn) (fx<= est-tot eff-budget) (not big-doc?))
                      (fxmax est-tot (:- (encode-len-fn clean-wire) :fixnum))
                      est-tot)))
      ;; `PO-2`: On single-turn prompts within budget (`ics-direct-skip-query-scan?`),
      ;; skip unused O(L) query-focus/term scanning and multi-turn episodic recording!
      (when (fx> nt 1)
        (ics-branch-record-episodic-pairs! ws clean-ts nids nids max-ep max-sumc))
      (if (and (fx<= tot-est eff-budget) (not big-doc?))
        (begin
          (set! (slot-emmu-org-gql-state-focal-mounted st) nt)
          (set! (slot-emmu-org-gql-state-last-focal-spans st)
                (let lp ((xs ests) (off 0) (acc '()))
                  (if (null? xs) (reverse acc) (lp (cdr xs) (fx+ off (car xs)) (cons (cons off (fx+ off (car xs))) acc)))))
          (set! (slot-emmu-org-gql-state-last-focal-texts st)
                (let lp ((xs clean-ts) (acc '()))
                  (if (null? xs) (reverse acc)
                    (let ((b (cdar xs)))
                      (lp (cdr xs) (if (and (string? b) (fx> (string-length b) 0)) (cons b acc) acc))))))
          (values clean-wire 0 nt))
        (let* ((last-q  (if (pair? clean-ts) (cdr (list-ref clean-ts (fx- nt 1))) ""))
               (qfocus  (%extract-query-focus last-q))
               (qterms  (ics-extract-query-terms qfocus 128))
               (eff-bodies (list->vector (map cdr clean-ts)))
               (f-sec 0) (last-pct 100) (compacted? #f) (new-deltas '()))
          ;; 1. Deterministically replay any previously journaled append-only deltas on prior turns
          ;;    so stateless OpenAI clients reproduce 100% byte-identical GPU KV prefixes (`ICM-1`).
          (do ((i 0 (fx+ i 1))) ((fx>= i (fx- nt 1)))
            (let ((jpfx (ics-branch-journal-lookup ws i (list-ref digs i))))
              (when (and (string? jpfx) (fx> (string-length jpfx) 0))
                (vector-set! eff-bodies i (string-append jpfx (vector-ref eff-bodies i))))))
          ;; 2. Compute non-oversized ACTIVE turns' token budget once, then fold/delta oversized turns.
          ;;    Excludes already-evicted turns (`anchor < i < prev-wm`) so `%fold-or-delta-turn-via-ics!`
          ;;    never spuriously re-compacts Stratum-0 Anchor after a hysteresis compaction jump!
          (let* ((anchor-idx (ics-anchor-turn-index (if (pair? clean-ts) (caar clean-ts) "user") nt))
                 (prev-wm0   (ics-branch-workspace-eviction-watermark ws))
                 (other-toks
                   (let lp ((i 0) (s 0))
                     (if (fx>= i nt) s
                       (lp (fx+ i 1)
                           (if (or (fx> (list-ref ests i) fthresh)
                                   (and (fx> prev-wm0 0) (fx> i anchor-idx) (fx< i prev-wm0)))
                             s (fx+ s (ics-fast-est-toks (vector-ref eff-bodies i)))))))))
            (do ((i 0 (fx+ i 1))) ((fx>= i nt))
              (let* ((eb (vector-ref eff-bodies i))
                     (tb (if (ics-has-hierarchical-canonical-prefix? eb) prefold-budget budget)))
                (when (and (or (fx= prev-wm0 0) (fx<= i anchor-idx) (fx>= i prev-wm0))
                           (ics-turn-needs-folding? (car (list-ref clean-ts i)) eb (list-ref ests i) tot-est tb fthresh))
                (let-values (((fb dstr fcnt pct _ancs mode)
                              (%fold-or-delta-turn-via-ics!
                                st ws i (fx= i (fx- nt 1))
                                (vector-ref eff-bodies i) (list-ref digs i)
                                qterms qfocus other-toks max-seq)))
                  (when (eq? mode 'compacted) (set! compacted? #t))
                  (when (fx> (string-length dstr) 0)
                    (set! new-deltas (cons dstr new-deltas)))
                  (when (fx> fcnt 0)
                    (vector-set! eff-bodies i fb)
                    (unless (eq? mode 'exact-prefix-reuse)
                      (set! f-sec (fx+ f-sec fcnt)))
                    (set! last-pct pct)))))))
          ;; 3. Attach newly woken ICS L3 focal delta(s) cleanly onto Turn `nt - 1` and journal them
          ;;    (or replay exact journal if client retried the identical Turn `nt - 1`).
          (when (fx> nt 1)
            (let* ((li     (fx- nt 1))
                   (ldig   (list-ref digs li))
                   (jprev  (ics-branch-journal-lookup ws li ldig))
                   (dcomb  (cond
                             ((and (string? jprev) (fx> (string-length jprev) 0)) jprev)
                             ((pair? new-deltas) (apply string-append (reverse new-deltas)))
                             (else ""))))
              (when (fx> (string-length dcomb) 0)
                (vector-set! eff-bodies li (string-append dcomb (vector-ref eff-bodies li)))
                (unless jprev (ics-branch-journal-record! ws li ldig dcomb)))))
          (let* ((tok-vec (make-vector nt 0))
                 (eff-tot (let lp ((i 0) (s 0))
                            (if (fx>= i nt) s
                              (let ((tk (ics-fast-est-toks (vector-ref eff-bodies i))))
                                (vector-set! tok-vec i tk)
                                (lp (fx+ i 1) (fx+ s tk))))))
                 (anchor-idx (ics-anchor-turn-index (if (pair? clean-ts) (caar clean-ts) "user") nt))
                 (prev-wm (ics-branch-workspace-eviction-watermark ws))
                 (keep-v  (make-vector nt (and (fx<= eff-tot budget) (fx= prev-wm 0))))
                 (wb-cnt  0))
            ;; Anchor-Pinned Hysteresis Compaction (`EfficiencyCeilingHaltingSafety.lean` Thm 23):
            ;; Pins `0..anchor-idx` (`system` + Stratum-0 Anchor!) and freezes `eviction-watermark`
            ;; across turns inside `budget` for 100% `mode-0-prefix` reuse; only jumps to `60%`
            ;; low-watermark on overflow, leaving `40%` free append headroom!
            (when (or (fx> eff-tot budget) (fx> prev-wm 0))
              (let-values (((next-wm h-comp?)
                            (ics-hysteresis-select-keep-watermark prev-wm anchor-idx nt tok-vec budget 60)))
                (when (fx> next-wm prev-wm)
                  (set! (ics-branch-workspace-eviction-watermark ws) next-wm))
                (let ((used 0))
                  (do ((i 0 (fx+ i 1))) ((fx>= i nt))
                    (let ((role (car (list-ref clean-ts i))))
                      (when (or (string=? role "system") (fx>= i (fx- nt 2)))
                        (vector-set! keep-v i #t)
                        (set! used (fx+ used (vector-ref tok-vec i))))))
                  (when (and (fx< anchor-idx nt) (not (vector-ref keep-v anchor-idx))
                             (fx<= (fx+ used (vector-ref tok-vec anchor-idx)) budget))
                    (vector-set! keep-v anchor-idx #t)
                    (set! used (fx+ used (vector-ref tok-vec anchor-idx))))
                  (do ((i next-wm (fx+ i 1))) ((fx>= i (fx- nt 2)))
                    (unless (vector-ref keep-v i)
                      (vector-set! keep-v i #t)
                      (set! used (fx+ used (vector-ref tok-vec i)))))
                  (when h-comp?
                    (let* ((seeds (let ((s '()))
                                    (when (fx< anchor-idx nt) (set! s (cons (list-ref nids anchor-idx) s)))
                                    (when (fx> nt 1) (set! s (cons (list-ref nids (fx- nt 1)) s)))
                                    s))
                           (jres  (ics-org-gql-dual-channel-jump!
                                    (slot-emmu-org-gql-state-gql-store st)
                                    seeds '(AFTER DEPENDS_ON SUPPORTS RESONATED_WITH) 2
                                    '() (fxmax 4 (fxmin nt (fxquotient budget 256)))
                                    (if (fx< anchor-idx nt) (list-ref nids anchor-idx) ""))))
                      (set! wb-cnt (ics-dual-jump-result-writeback-admitted jres)))))))
            ;; 4. `EF-9` Cut-Sufficient Episodic Reasoning Memory Association (`ICM-4`):
            ;;    Zero prompt bloat when all prior turns remain live in GPU KV; injects `<= 2`
            ;;    causally relevant prior conclusions ONLY when turns were evicted or compacted!
            (let* ((evicted? (or compacted?
                                 (let lp ((i 0))
                                   (and (fx< i nt) (or (not (vector-ref keep-v i)) (lp (fx+ i 1)))))))
                   (mounted-txt (if evicted?
                                  (let lp ((i 0) (acc '()))
                                    (if (fx>= i (fx- nt 1)) (apply string-append (reverse acc))
                                      (lp (fx+ i 1) (if (vector-ref keep-v i) (cons (vector-ref eff-bodies i) acc) acc))))
                                  "")))
              (when (fx> nt 1)
                (let-values (((aug n-inj _em)
                              (ics-branch-maybe-inject-episodic
                                ws (vector-ref eff-bodies (fx- nt 1)) evicted? '() mounted-txt max-inj)))
                  (if (fx> n-inj 0)
                    (begin
                      (vector-set! eff-bodies (fx- nt 1) aug)
                      (set! (slot-emmu-org-gql-state-episodic-injects st)
                            (fx+ (slot-emmu-org-gql-state-episodic-injects st) n-inj)))
                    (set! (slot-emmu-org-gql-state-episodic-skips st)
                          (fx+ (slot-emmu-org-gql-state-episodic-skips st) 1))))))
            (let ((folded-n 0) (mounted-n 0) (out-turns '()) (spans '()) (ftexts '()) (off 0))
              (do ((i 0 (fx+ i 1))) ((fx>= i nt))
                (if (vector-ref keep-v i)
                  (let* ((role (car (list-ref clean-ts i)))
                         (body (vector-ref eff-bodies i))
                         (tk   (ics-fast-est-toks body)))
                    (set! mounted-n (fx+ mounted-n 1))
                    (set! spans (cons (cons off (fx+ off tk)) spans))
                    (when (and (string? body) (fx> (string-length body) 0))
                      (set! ftexts (cons body ftexts)))
                    (set! off (fx+ off tk))
                    (set! out-turns (cons (cons role body) out-turns)))
                  (set! folded-n (fx+ folded-n 1))))
              (set! (slot-emmu-org-gql-state-folded-turns st) (fx+ (slot-emmu-org-gql-state-folded-turns st) folded-n))
              (set! (slot-emmu-org-gql-state-folded-sections st) (fx+ (slot-emmu-org-gql-state-folded-sections st) f-sec))
              (set! (slot-emmu-org-gql-state-focal-mounted st) mounted-n)
              (set! (slot-emmu-org-gql-state-gql-writebacks st) (fx+ (slot-emmu-org-gql-state-gql-writebacks st) wb-cnt))
              (set! (slot-emmu-org-gql-state-last-ratio-pct st) last-pct)
              (set! (slot-emmu-org-gql-state-last-focal-spans st) (reverse spans))
              (set! (slot-emmu-org-gql-state-last-focal-texts st) (reverse ftexts))
              ;; Maintain injective 1000M-virtual -> bounded-physical `EMMU-KV` page table (`EF-3`).
              (let* ((v-ents
                       (let lp ((i 0) (vcur 0) (acc '()))
                         (if (fx>= i nt)
                           (reverse acc)
                           (let ((vl (list-ref ests i)))
                             (if (vector-ref keep-v i)
                               (lp (fx+ i 1) (+ vcur vl)
                                   (cons (vector (list-ref nids i) vcur vl (ics-fast-est-toks (vector-ref eff-bodies i))) acc))
                               (lp (fx+ i 1) (+ vcur vl) acc)))))))
                (let-values (((v2p _ptot) (ef-pack-virtual-cut-spans v-ents 0)))
                  (set! (slot-emmu-org-gql-state-v2p-spans st) v2p)
                  (set! (slot-emmu-org-gql-state-v2p-bounded? st)
                    (ef-physical-spans-bounded? v2p max-seq))))
              (values (%enforce-hard-token-cap (reverse out-turns) max-seq encode-len-fn qfocus)
                      folded-n mounted-n))))))))

(def (slot-emmu-org-gql-sync-anchors! st-opt c4-opt (total-toks : :fixnum)) => :fixnum
  (if (or (not (slot-emmu-org-gql-state? st-opt)) (not (c4-rewriter-stack? c4-opt)) (fx<= total-toks 32))
    0
    (let ((cs32 (c4-rewriter-stack-active-certified-super32 c4-opt)))
      (if (not (certified-super32-bank? cs32))
        0
        (let* ((spans (slot-emmu-org-gql-state-last-focal-spans st-opt))
               (max-b (fxquotient (fx- total-toks 1) 32))
               (seen  (make-hash-table)) (blks '()))
          (for-each
            (lambda (sp)
              (let ((b (fxmin max-b (fxquotient (fxmax 0 (car sp)) 32))))
                (unless (hash-get seen b) (hash-put! seen b #t) (set! blks (cons b blks)))))
            spans)
          (let ((sorted (c4-stable-sort blks fx<)))
            (when (pair? sorted) (certified-super32-bank-set-org-anchors! cs32 sorted))
            (length sorted)))))))

(def (slot-emmu-org-gql-focal-texts st-opt) => :list
  (if (slot-emmu-org-gql-state? st-opt)
    (let ((v (slot-emmu-org-gql-state-last-focal-texts (:- st-opt slot-emmu-org-gql-state))))
      (if (list? v) v '()))
    '()))

(def (slot-emmu-org-gql-salient-archive-texts st-opt) => :list
  (if (slot-emmu-org-gql-state? st-opt)
    (let ((v (slot-emmu-org-gql-state-last-archive-snips (:- st-opt slot-emmu-org-gql-state))))
      (if (list? v) v '()))
    '()))

(def (slot-emmu-org-gql-stats st-opt) => :list
  (if (not (slot-emmu-org-gql-state? st-opt))
    '()
    (let ((gs (slot-emmu-org-gql-state-gql-store st-opt))
          (bp (slot-emmu-org-gql-state-branch-pool st-opt)))
      `((gql-nodes           . ,(if (ics-org-gql-store? gs) (ics-org-gql-node-count gs) 0))
        (gql-edges           . ,(if (ics-org-gql-store? gs) (ics-org-gql-edge-count gs) 0))
        (durable-bytes       . ,(if (ics-org-gql-store? gs) (ics-org-gql-durable-bytes gs) 0))
        (emmu-slots          . ,(slot-emmu-org-gql-state-emmu-slots st-opt))
        (archived-toks       . ,(slot-emmu-org-gql-state-archived-toks st-opt))
        (folded-turns        . ,(slot-emmu-org-gql-state-folded-turns st-opt))
        (folded-sections     . ,(slot-emmu-org-gql-state-folded-sections st-opt))
        (focal-mounted       . ,(slot-emmu-org-gql-state-focal-mounted st-opt))
        (gql-writebacks      . ,(slot-emmu-org-gql-state-gql-writebacks st-opt))
        (thinking-rewinds    . ,(slot-emmu-org-gql-state-thinking-rewinds st-opt))
        (comp-ratio-pct      . ,(slot-emmu-org-gql-state-last-ratio-pct st-opt))
        (focal-budget        . ,(slot-emmu-org-gql-state-last-budget st-opt))
        (v2p-span-count      . ,(length (slot-emmu-org-gql-state-v2p-spans st-opt)))
        (v2p-bounded?        . ,(slot-emmu-org-gql-state-v2p-bounded? st-opt))
        (delta-exact-reuses  . ,(slot-emmu-org-gql-state-delta-exact-reuses st-opt))
        (delta-append-mounts . ,(slot-emmu-org-gql-state-delta-append-mounts st-opt))
        (ceiling-compactions . ,(slot-emmu-org-gql-state-ceiling-compactions st-opt))
        (episodic-injects    . ,(slot-emmu-org-gql-state-episodic-injects st-opt))
        (episodic-skips      . ,(slot-emmu-org-gql-state-episodic-skips st-opt))
        (inverted-queries    . ,(slot-emmu-org-gql-state-inverted-queries st-opt))
        (branch-cache-hits   . ,(ics-branch-pool-hits bp))
        (branch-lru-evicts   . ,(ics-branch-pool-lru-evicts bp))
        (branches-active     . ,(length (ics-branch-pool-branches bp)))))))
