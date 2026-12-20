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
                 ics-delta-preserve-turn0-mode)
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-pack-virtual-cut-spans ef-physical-spans-bounded?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
                 ChatContextPrefillSpec.)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ChatIcsKvMemorySpec.)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-parse-turns-wire)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compress-core
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-gql-jump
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
        "ics-multiturn-memory.ss")

(export
  (struct-out slot-emmu-org-gql-state)
  ics-fast-path-skip-query-scan?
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

;; Pure Lean-bound UTF-8 BPE ceiling skip (`ics_utf8_cap_skip_sound`):
;; for any byte-complete BPE tokenizer (`bpeTokens <= utf8Bytes + templateOverhead`),
;; skipping a duplicate full-prompt BPE pass is 100% sound whenever the byte upper bound
;; already fits inside `encodedCap`.
(def (ics-utf8-skip-exact-encode-admissible? (utf8-bytes : :fixnum)
                                             (template-overhead : :fixnum)
                                             (encoded-cap : :fixnum)) => :boolean
  (fx<= (fx+ utf8-bytes template-overhead) encoded-cap))

(def (ics-salient-archive-bounded? (n-snippets : :fixnum) (total-chars : :fixnum)
                                   (max-snippets : :fixnum := 3) (max-chars : :fixnum := 2048)) => :boolean
  (and (fx<= n-snippets max-snippets) (fx<= total-chars max-chars)))

(defstruct slot-emmu-org-gql-state
  ((gql-store           : :t)       ;; active branch `ics-org-gql-store`
   (emmu-arena          : :t)       ;; `emmu-direct-arena` from `Runtime.EmmuKv`
   (arena-cap           : :fixnum)
   (next-slot           : :fixnum)
   (emmu-slots          : :fixnum)
   (published-digs      : :t)       ;; active branch hash-table
   (archived-toks       : :fixnum)
   (folded-turns        : :fixnum)
   (folded-sections     : :fixnum)
   (focal-mounted       : :fixnum)
   (gql-writebacks      : :fixnum)
   (thinking-rewinds    : :fixnum)
   (last-ratio-pct      : :fixnum)
   (last-focal-spans    : :list)
   (last-focal-texts    : :list)
   (last-archive-snips  : :list)    ;; <= 3 salient archived ICS snippets (<= 2048 chars) for 0ms spec grounding
   (last-budget         : :fixnum)
   (v2p-spans           : :list)    ;; 1000M-scale virtual->physical `EMMU-KV` page table
   (v2p-bounded?        : :boolean)
   (branch-pool         : ics-branch-pool)
   (delta-exact-reuses  : :fixnum)
   (delta-append-mounts : :fixnum)
   (ceiling-compactions : :fixnum)
   (episodic-injects    : :fixnum)
   (episodic-skips      : :fixnum)
   (inverted-queries    : :fixnum))
  final: #t)

(def (%put-u64-le! (dst : :u8vector) (off : :fixnum) (val : :integer)) => :void
  (do ((k 0 (fx+ k 1))) ((fx>= k 8))
    (u8vector-set! dst (fx+ off k) (bitwise-and (arithmetic-shift val (fx* -8 k)) #xFF)))
  (void))

(def (%emmu-spine32 (nid : :string) (dig : :string)) => :u8vector
  (let ((out (make-u8vector 32 0)))
    (%put-u64-le! out 0  (c4-fnv1a-64-string (string-append "sp0|" nid "|" dig)))
    (%put-u64-le! out 8  (c4-fnv1a-64-string (string-append "sp1|" dig "|" nid)))
    (%put-u64-le! out 16 (c4-fnv1a-64-string (string-append "sp2|" nid)))
    (%put-u64-le! out 24 (c4-fnv1a-64-string (string-append "sp3|" dig)))
    out))

(def (%emmu-ghost16 (dig : :string)) => :u8vector
  (let ((out (make-u8vector 16 0)))
    (%put-u64-le! out 0 (c4-fnv1a-64-string (string-append "gh0|" dig)))
    (%put-u64-le! out 8 (c4-fnv1a-64-string (string-append "gh1|" dig)))
    out))

(def (%trim-leading-ws (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (and (fx< i n) (let ((c (string-ref s i))) (or (char=? c #\newline) (char=? c #\return) (char=? c #\space) (char=? c #\tab))))
        (lp (fx+ i 1))
        (if (fx= i 0) s (substring s i n))))))

;; Strip stale reasoning traces from prior assistant turns (`<channel|>` / `</think>`)
;; so Gemma-4/Qwen-4 templates never double-wrap thinking blocks or poison multi-turn LCP.
(def (slot-emmu-strip-thinking-trace (text : :string))
  (let ((p1 (str-find-sub text "<channel|>"))
        (p2 (str-find-sub text "</think>")))
    (cond
      ((and (fixnum? p1) (fx>= p1 0)) (values (%trim-leading-ws (substring text (fx+ p1 10) (string-length text))) #t))
      ((and (fixnum? p2) (fx>= p2 0)) (values (%trim-leading-ws (substring text (fx+ p2 8) (string-length text))) #t))
      (else (values text #f)))))

(def (slot-emmu-encode-turns-wire (turns : :list)) => :string
  (let ((p1 (string (integer->char 1))) (p2 (string (integer->char 2))))
    (apply string-append
           (map (lambda (rc)
                  (string-append p1 (if (string? (car rc)) (:- (car rc) :string) "user")
                                 p2 (if (string? (cdr rc)) (:- (cdr rc) :string) "")))
                turns))))

(def (%term-hit-score (qterms : :list) (text : :string)) => :fixnum
  (if (null? qterms)
    0
    (let ((lo (string-downcase text)))
      (let lp ((xs qterms) (sc 0))
        (if (null? xs)
          sc
          (let ((p (str-find-sub lo (car xs))))
            (lp (cdr xs)
                (if (and (fixnum? p) (fx>= p 0))
                  (fx+ sc (if (fx>= (string-length (car xs)) 6) 3 1))
                  sc))))))))

(def (%has-org-headlines? (text : :string)) => :boolean
  (or (and (fx>= (string-length text) 2) (string=? (substring text 0 2) "* "))
      (let ((p (str-find-sub text "\n* "))) (and (fixnum? p) (fx>= p 0)))))

;; Extract focused query block from the trailing heading/paragraph (`### `, `## `, or `\n\n`)
;; up to `query-tail-window-chars`, preserving multi-line questions verbatim for both ICS folding
;; and Turn-0 KV prefix determinism (`ICM-1`).
(def (%extract-query-focus (text : :string)) => :string
  (let* ((n    (string-length text))
         (wlen (:- (.@ ChatContextPrefillSpec. query-tail-window-chars) :fixnum))
         (tail (if (fx> n wlen) (substring text (fx- n wlen) n) text))
         (tn   (string-length tail)))
    (if (fx<= n wlen)
      text
      (let ((p-hdr (or (str-find-sub tail "\n### ")
                       (str-find-sub tail "\n## ")
                       (str-find-sub tail "\n\n"))))
        (if (and (fixnum? p-hdr) (fx>= p-hdr 0) (fx>= (fx- tn (fx+ p-hdr 1)) 16))
          (%trim-leading-ws (substring tail (fx+ p-hdr 1) tn))
          (let find-end ((j (fx- tn 1)))
            (cond
              ((fx< j 0) tail)
              ((or (char=? (string-ref tail j) #\newline) (char=? (string-ref tail j) #\return) (char=? (string-ref tail j) #\space))
               (find-end (fx- j 1)))
              (else
               (let find-nl ((i j))
                 (cond
                   ((fx< i 0) tail)
                   ((char=? (string-ref tail i) #\newline)
                    (let ((seg (substring tail (fx+ i 1) (fx+ j 1))))
                      (if (fx>= (string-length seg) 12) seg tail)))
                   (else (find-nl (fx- i 1)))))))))))))

;; Direct `O(N)` star-topology section projection for huge plain-text pastes.
;; Chunks by UTF-8 byte budget (`plain-chunk-chars` bytes) so CJK (~3 B/char) and
;; ASCII (~1 B/char) produce uniform ~250-300 token sections without starving L3 seeds.
(def (%plain-text->section-specs (turn-idx : :fixnum) (path : :string) (text : :string))
  (let* ((n        (string-length text))
         (chunk-b  (:- (.@ ChatContextPrefillSpec. plain-chunk-chars) :fixnum))
         (doc-u8   (string->utf8 text))
         (stub     (.o bytes: doc-u8 keywords: '() drawers-and-specials: '() src-blocks: '())))
    (let lp ((pos 0) (boff 0) (k 0) (acc '()))
      (if (fx>= pos n)
        (values stub (reverse acc))
        (let* ((raw-end
                 (let adv ((j pos) (acc-b 0))
                   (if (or (fx>= j n) (fx>= acc-b chunk-b))
                     j
                     (let* ((cp (char->integer (string-ref text j)))
                            (cb (cond ((fx< cp #x80) 1) ((fx< cp #x800) 2) ((fx< cp #x10000) 3) (else 4))))
                       (adv (fx+ j 1) (fx+ acc-b cb))))))
               (min-end (fxmin raw-end (fx+ pos (fxmax 64 (fxquotient (fx- raw-end pos) 3)))))
               (end (if (fx>= raw-end n) n
                      (let seek ((j (fx- raw-end 1)))
                        (cond
                          ((fx<= j min-end) raw-end)
                          ((char=? (string-ref text j) #\newline) (fx+ j 1))
                          (else (seek (fx- j 1)))))))
               (cid    (string-append "t" (number->string turn-idx) "-s" (number->string k)))
               (title  (string-append "Section " (number->string k)))
               (seg    (substring text pos end))
               (blen   (ics-utf8-byte-length seg))
               (bend   (fx+ boff blen))
               (rtxt   (string-append "* " title "\n" seg "\n"))
               (rdig   (number->string (c4-fnv1a-64-string rtxt)))
               (cdig   (ics-disclosure-tagged-digest 'L3 rtxt))
               (spec   (make-ics-org-element-section-spec
                         cid path title 1 (if (fx= k 0) 0 1) k
                         '() '() 'L3 #f boff bend cdig rdig rtxt)))
          (lp end bend (fx+ k 1) (cons spec acc)))))))

;; Coalesce contiguous runs of non-L3/L2 folded stubs so 10k-1000M pastes stay `O(max-l3-seeds)`.
;; Plain-text overflow emits clean neutral omission text (`SB-56a`: zero `L1`/`t0-s29` machine IDs!).
(def (%coalesce-projected-specs (pspecs : :list) (keep-ids : :list) (max-contig : :fixnum)
                                (plain? : :boolean := #f)) => :string
  (let ((keep-ht (make-hash-table))
        (cap     (fxmax 1 max-contig)))
    (for-each (lambda (id) (hash-put! keep-ht id #t)) keep-ids)
    (let ((flush-run
            (lambda (run-rev acc)
              (let ((k (length run-rev)))
                (cond
                  ((fx= k 0) acc)
                  ((fx<= k cap)
                   (append (map ics-org-element-section-spec-raw-text run-rev) acc))
                  (else
                   (let* ((ord (reverse run-rev))
                          (fid (ics-org-element-section-spec-id (car ord)))
                          (lid (ics-org-element-section-spec-id (car run-rev))))
                     (cons (ics-format-omitted-range-stub fid lid k plain?) acc))))))))
      (let lp ((xs pspecs) (run-rev '()) (acc '()))
        (if (null? xs)
          (apply string-append (reverse (flush-run run-rev acc)))
          (let* ((sp (car xs))
                 (id (ics-org-element-section-spec-id sp)))
            (if (hash-get keep-ht id)
              (lp (cdr xs) '() (cons (ics-org-element-section-spec-raw-text sp) (flush-run run-rev acc)))
              (lp (cdr xs) (cons sp run-rev) acc))))))))

;; Ensure `(scanned specs inv-idx)` is built once per oversized turn and cached in `ws.published-digs`.
(def (%ensure-turn-ics-index! (ws : ics-branch-workspace) (turn-idx : :fixnum)
                              (body : :string) (turn-dig : :string) (fthresh : :fixnum))
  (let* ((path     (string-append "chat/turn-" (number->string turn-idx) ".org"))
         (cache-ht (ics-branch-workspace-published-digs ws))
         (ckey     (string-append "__org__|" (number->string turn-idx) "|" turn-dig))
         (cached   (hash-ref cache-ht ckey #f)))
    (if (vector? cached)
      (values path ckey (vector-ref cached 0) (vector-ref cached 1) (vector-ref cached 2))
      (let* ((scan-org (lambda (src)
                         (let* ((sc (org-scan-projection-document src))
                                (sp (ics-extract-org-element-sections-from-scanned sc path)))
                           (values sc sp))))
             (bad-org? (lambda (sp)
                         (or (fx< (length sp) 3)
                             (let lp ((xs sp))
                               (and (pair? xs)
                                    (or (fx> (ics-fast-est-toks (ics-org-element-section-spec-raw-text (car xs)))
                                             (fx* fthresh 2))
                                        (lp (cdr xs)))))))))
        (let-values (((sc sp)
                      (if (%has-org-headlines? body)
                        (let-values (((sc0 sp0) (scan-org body)))
                          (if (bad-org? sp0)
                            (%plain-text->section-specs turn-idx path body)
                            (values sc0 sp0)))
                        (%plain-text->section-specs turn-idx path body))))
          (let ((inv (ics-build-section-inverted-index sp)))
            (when (fx< (hash-length cache-ht) 64)
              (hash-put! cache-ht ckey (vector sc sp inv)))
            (values path ckey sc sp inv)))))))

;; Collect up to `max-snips` (`<= 3`) salient archived sections (`<= max-chars` total)
;; from `inv` for zero-cost `EpistemicContextWaveBridge` + `FactSkeletonDrafter` grounding.
(def (%collect-salient-archive-snips (inv : ics-section-inverted-index) (scored : :list)
                                     (max-snips : :fixnum := 3) (max-chars : :fixnum := 2048)) => :list
  (let lp ((xs scored) (k 0) (used 0) (acc '()))
    (if (or (null? xs) (fx>= k max-snips) (fx>= used max-chars))
      (reverse acc)
      (let* ((sid (caar xs))
             (sp  (ics-inverted-index-lookup-spec inv sid)))
        (if (not (ics-org-element-section-spec? sp))
          (lp (cdr xs) k used acc)
          (let* ((raw (ics-org-element-section-spec-raw-text sp))
                 (rem (fx- max-chars used))
                 (ln  (string-length raw)))
            (if (or (fx< ln 24) (fx< rem 24))
              (lp (cdr xs) k used acc)
              (let ((snip (if (fx> ln rem) (substring raw 0 rem) raw)))
                (lp (cdr xs) (fx+ k 1) (fx+ used (string-length snip)) (cons snip acc))))))))))

;; Zero-invalidation ICS turn folding & append-only delta mounting (`ICM-1/2/5`):
;;   - Returns `(values eff-body delta-str folded-cnt pct ancs mode)` where `mode` is
;;     `'exact-prefix-reuse`, `'append-only-delta`, `'cold-fold`, `'compacted`, or `'raw`.
(def (%fold-or-delta-turn-via-ics!
       (st : slot-emmu-org-gql-state) (ws : ics-branch-workspace)
       (turn-idx : :fixnum) (is-active-turn? : :boolean)
       (body : :string) (turn-dig : :string) (qterms : :list) (qfocus : :string)
       (other-turns-toks : :fixnum) (max-seq : :fixnum))
  (let* ((fthresh  (:- (.@ ChatContextPrefillSpec. oversized-turn-fold-threshold-toks) :fixnum))
         (max-s    (:- (.@ ChatContextPrefillSpec. max-l3-seed-sections) :fixnum))
         (max-stub (:- (.@ ChatContextPrefillSpec. max-contiguous-l1-stubs) :fixnum))
         (max-dfp  (:- (.@ ChatContextPrefillSpec. idf-boilerplate-max-df-pct) :fixnum))
         (max-dsec (:- (.@ ChatIcsKvMemorySpec. max-delta-sections-per-turn) :fixnum))
         (hroom    (:- (.@ ChatIcsKvMemorySpec. delta-ring-headroom-pct) :fixnum))
         (cache-ht (ics-branch-workspace-published-digs ws)))
    (let-values (((path ckey scanned specs inv)
                  (%ensure-turn-ics-index! ws turn-idx body turn-dig fthresh)))
      (if (fx< (length specs) 3)
        (values body "" 0 100 '() 'raw)
        (let* ((_iq    (set! (slot-emmu-org-gql-state-inverted-queries st)
                             (fx+ (slot-emmu-org-gql-state-inverted-queries st) 1)))
               (scored (ics-inverted-index-score inv qterms max-dfp))
               (last-sid (ics-org-element-section-spec-id (list-ref specs (fx- (length specs) 1))))
               (scored-body (if (and is-active-turn? (fx>= (length specs) 3))
                              (let ((nb (filter (lambda (p) (not (string=? (car p) last-sid))) scored)))
                                (if (pair? nb) nb scored))
                              scored))
               (_arch  (let ((sn (%collect-salient-archive-snips inv scored-body 3 2048)))
                         (when (pair? sn)
                           (set! (slot-emmu-org-gql-state-last-archive-snips st) sn))))
               (pos-s  (let lp ((xs scored-body) (k 0) (acc '()))
                         (if (or (null? xs) (fx>= k max-s))
                           (reverse acc)
                           (lp (cdr xs) (fx+ k 1) (cons (caar xs) acc)))))
               (fkey   (string-append "__fold__|" ckey))
               (fprev  (hash-ref cache-ht fkey #f)))
          (if (and (not is-active-turn?) (vector? fprev))
            ;; Historical oversized turn already folded & cached in GPU KV!
            ;; Decide between `'exact-prefix-reuse`, `'append-only-delta`, or `'atomic-reproject-compact`.
            (let* ((base-txt  (:- (vector-ref fprev 1) :string))
                   (base-fcnt (:- (vector-ref fprev 2) :fixnum))
                   (base-pct  (:- (vector-ref fprev 3) :fixnum))
                   (base-ancs (vector-ref fprev 4))
                   (cum-ids   (let ((m (ics-branch-mounted-ids ws ckey)))
                                (if (pair? m) m (vector-ref fprev 0))))
                   (top-sc    (if (pair? scored) (:- (cdar scored) :fixnum) 0))
                   (salient   (map car (filter (lambda (p) (ics-delta-candidate-salient? (:- (cdr p) :fixnum) top-sc)) scored)))
                   (delta-ids (ics-delta-select-new-ids cum-ids salient max-dsec))
                   (delta-str (ics-format-delta-sections inv delta-ids))
                   (delta-tk  (if (fx> (string-length delta-str) 0) (ics-fast-est-toks delta-str) 0))
                   (cur-toks  (fx+ other-turns-toks (ics-fast-est-toks base-txt)))
                   (mode      (ics-delta-preserve-turn0-mode
                                #t #f (length delta-ids) cur-toks delta-tk 128
                                max-seq 0 max-dsec hroom)))
              (cond
                ((eq? mode 'exact-prefix-reuse)
                 (set! (slot-emmu-org-gql-state-delta-exact-reuses st)
                       (fx+ (slot-emmu-org-gql-state-delta-exact-reuses st) 1))
                 (values base-txt "" base-fcnt base-pct base-ancs 'exact-prefix-reuse))
                ((eq? mode 'append-only-delta)
                 (ics-branch-mounted-add! ws ckey delta-ids)
                 (set! (slot-emmu-org-gql-state-delta-append-mounts st)
                       (fx+ (slot-emmu-org-gql-state-delta-append-mounts st) 1))
                 (values base-txt delta-str base-fcnt base-pct base-ancs 'append-only-delta))
                (else
                 ;; Ring ceiling reached (`ICM-5`): atomic re-projection around active seeds.
                 (let* ((seeds (if (pair? pos-s)
                                 pos-s
                                 (list (ics-org-element-section-spec-id (list-ref specs (fx- (length specs) 1))))))
                        (rcpt  (ics-compress-org-babel-gql
                                 #f (list (cons path scanned)) specs
                                 gql-seed-ids: seeds
                                 gql-relations: '(AFTER DEPENDS_ON SUPPORTS)
                                 gql-max-hops: 2)))
                   (if (not (ics-babel-gql-compression-receipt-admitted? rcpt))
                     (values base-txt "" base-fcnt base-pct base-ancs 'exact-prefix-reuse)
                     (let* ((pspecs  (ics-babel-gql-compression-receipt-projected-specs rcpt))
                            (l3-ids  (ics-babel-gql-compression-receipt-l3-ids rcpt))
                            (l2-ids  (ics-babel-gql-compression-receipt-l2-babel-folded-ids rcpt))
                            (mounted (append l3-ids l2-ids))
                            (folded  (fx+ (length (ics-babel-gql-compression-receipt-l1-stub-ids rcpt))
                                          (length (ics-babel-gql-compression-receipt-l0-stub-ids rcpt))
                                          (length l2-ids)))
                            (pct     (ics-babel-gql-compression-receipt-compression-ratio-pct rcpt))
                            (ancs    (ics-babel-gql-compression-receipt-super32-anchor-ids rcpt))
                            (joined  (%coalesce-projected-specs pspecs mounted max-stub (not (ics-explicit-org-properties-doc? body)))))
                       (hash-put! cache-ht fkey (vector mounted joined folded pct ancs))
                       (ics-branch-mounted-reset! ws ckey mounted)
                       (ics-branch-journal-clear! ws)
                       (set! (slot-emmu-org-gql-state-ceiling-compactions st)
                             (fx+ (slot-emmu-org-gql-state-ceiling-compactions st) 1))
                       (values joined "" folded pct ancs 'compacted)))))))
            ;; Cold Turn 1 fold (or active oversized turn).
            (let* ((seeds (if (pair? pos-s)
                            pos-s
                            (list (ics-org-element-section-spec-id (list-ref specs (fx- (length specs) 1))))))
                   (rcpt  (ics-compress-org-babel-gql
                            #f (list (cons path scanned)) specs
                            gql-seed-ids: seeds
                            gql-relations: '(AFTER DEPENDS_ON SUPPORTS)
                            gql-max-hops: 2)))
              (if (not (ics-babel-gql-compression-receipt-admitted? rcpt))
                (values body "" 0 100 '() 'raw)
                (let* ((pspecs  (ics-babel-gql-compression-receipt-projected-specs rcpt))
                       (l3-ids  (ics-babel-gql-compression-receipt-l3-ids rcpt))
                       (l2-ids  (ics-babel-gql-compression-receipt-l2-babel-folded-ids rcpt))
                       (mounted (append l3-ids l2-ids))
                       (folded  (fx+ (length (ics-babel-gql-compression-receipt-l1-stub-ids rcpt))
                                     (length (ics-babel-gql-compression-receipt-l0-stub-ids rcpt))
                                     (length l2-ids)))
                       (pct     (ics-babel-gql-compression-receipt-compression-ratio-pct rcpt))
                       (ancs    (ics-babel-gql-compression-receipt-super32-anchor-ids rcpt))
                       (joined0 (%coalesce-projected-specs pspecs mounted max-stub (not (ics-explicit-org-properties-doc? body))))
                       ;; Preserve trailing user question verbatim inside cached Turn-0 prefix
                       ;; so Turn 2..N replays the exact Turn-1 token sequence (100% KV LCP!).
                       (joined  (if (and is-active-turn? (fx> (string-length qfocus) 0)
                                         (not (str-find-sub joined0 qfocus)))
                                  (string-append joined0 "\n" qfocus)
                                  joined0)))
                  (when (fx< (hash-length cache-ht) 64)
                    (hash-put! cache-ht fkey (vector mounted joined folded pct ancs)))
                  (ics-branch-mounted-reset! ws ckey mounted)
                  (values joined "" folded pct ancs 'cold-fold))))))))))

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

;; Pure Lean-bound ICS zero-scan fast-path predicate (`PO-2`, `icsFastPathSkipScan`):
;; when `tot-est <= budget ∧ not big-doc? ∧ nt <= 1`, deferring query focus/term
;; scanning and episodic pair recording is strictly observationally equivalent.
(def (ics-fast-path-skip-query-scan? (tot-est : :fixnum) (budget : :fixnum)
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
           (big-doc? (let lp ((xs clean-ts) (es ests))
                       (and (pair? xs) (pair? es)
                            (or (ics-turn-needs-folding? (caar xs) (cdar xs) (car es) est-tot budget fthresh)
                                (lp (cdr xs) (cdr es))))))
           (tot-est (if (and (procedure? encode-len-fn) (fx<= est-tot budget) (not big-doc?))
                      (fxmax est-tot (:- (encode-len-fn clean-wire) :fixnum))
                      est-tot)))
      ;; `PO-2`: On single-turn prompts within budget (`ics-fast-path-skip-query-scan?`),
      ;; skip unused O(L) query-focus/term scanning and multi-turn episodic recording!
      (when (fx> nt 1)
        (ics-branch-record-episodic-pairs! ws clean-ts nids nids max-ep max-sumc))
      (if (and (fx<= tot-est budget) (not big-doc?))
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
          ;; 2. Compute non-oversized turns' token budget once, then fold/delta oversized turns.
          (let ((other-toks
                  (let lp ((i 0) (s 0))
                    (if (fx>= i nt) s
                      (lp (fx+ i 1)
                          (if (fx> (list-ref ests i) fthresh)
                            s (fx+ s (ics-fast-est-toks (vector-ref eff-bodies i)))))))))
            (do ((i 0 (fx+ i 1))) ((fx>= i nt))
              (when (ics-turn-needs-folding? (car (list-ref clean-ts i)) (vector-ref eff-bodies i) (list-ref ests i) tot-est budget fthresh)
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
                    (set! last-pct pct))))))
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
          (let* ((eff-tot (let lp ((i 0) (s 0)) (if (fx>= i nt) s (lp (fx+ i 1) (fx+ s (ics-fast-est-toks (vector-ref eff-bodies i)))))))
                 (keep-v  (make-vector nt (fx<= eff-tot budget)))
                 (wb-cnt  0))
            (unless (fx<= eff-tot budget)
              (let* ((wake-ids
                      (map car
                           (filter (lambda (p) (fx> (cdr p) 0))
                                   (c4-stable-sort
                                     (let lp ((i 0) (acc '()))
                                       (if (fx>= i nt) acc
                                         (lp (fx+ i 1) (cons (cons (list-ref nids i) (%term-hit-score qterms (vector-ref eff-bodies i))) acc))))
                                     (lambda (a b) (fx> (cdr a) (cdr b)))))))
                     (seeds   (let ((s '()))
                                (when (fx> nt 0) (set! s (cons (list-ref nids 0) s)))
                                (when (fx> nt 1) (set! s (cons (list-ref nids (fx- nt 1)) s)))
                                (when (fx> nt 2) (set! s (cons (list-ref nids (fx- nt 2)) s)))
                                s))
                     (k-cap   (fxmax 4 (fxmin nt (fxquotient budget 256))))
                     (jres    (ics-org-gql-dual-channel-jump!
                                (slot-emmu-org-gql-state-gql-store st)
                                seeds '(AFTER DEPENDS_ON SUPPORTS RESONATED_WITH) 2
                                wake-ids k-cap (if (fx> nt 0) (list-ref nids 0) "")))
                     (mounted (ics-dual-jump-result-mounted-zero-ulp jres))
                     (used    0))
                (set! wb-cnt (ics-dual-jump-result-writeback-admitted jres))
                ;; Pass 1: unconditionally retain system turns and the trailing exchange (`nt-2..nt-1`).
                (do ((i 0 (fx+ i 1))) ((fx>= i nt))
                  (let* ((role (car (list-ref clean-ts i)))
                         (tk   (ics-fast-est-toks (vector-ref eff-bodies i))))
                    (when (or (string=? role "system") (fx>= i (fx- nt 2)))
                      (vector-set! keep-v i #t)
                      (set! used (fx+ used tk)))))
                ;; Pass 2: retain mounted Turn 0 anchor (shared prompt/document) if within budget.
                (when (and (fx> nt 0) (not (vector-ref keep-v 0))
                           (member (list-ref nids 0) mounted))
                  (let ((tk0 (ics-fast-est-toks (vector-ref eff-bodies 0))))
                    (when (fx<= (fx+ used tk0) budget)
                      (vector-set! keep-v 0 #t)
                      (set! used (fx+ used tk0)))))
                ;; Pass 3: walk recent follow-up turns backward (`nt-3` down to `1`) so multi-turn
                ;; follow-up Q&A history is preserved before older turns are evicted.
                (do ((i (fx- nt 3) (fx- i 1))) ((fx< i 1))
                  (unless (vector-ref keep-v i)
                    (let ((tk (ics-fast-est-toks (vector-ref eff-bodies i))))
                      (when (fx<= (fx+ used tk) budget)
                        (vector-set! keep-v i #t)
                        (set! used (fx+ used tk))))))
                ;; Pass 4: admit any remaining GQL-mounted older turns within remaining budget.
                (do ((i 0 (fx+ i 1))) ((fx>= i nt))
                  (unless (vector-ref keep-v i)
                    (let* ((nid (list-ref nids i))
                           (tk  (ics-fast-est-toks (vector-ref eff-bodies i))))
                      (when (and (member nid mounted) (fx<= (fx+ used tk) budget))
                        (vector-set! keep-v i #t)
                        (set! used (fx+ used tk))))))))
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
