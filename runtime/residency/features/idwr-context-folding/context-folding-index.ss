;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding-index
;;;
;;; State struct, binary spine/ghost digests, Org/plain section projection,
;;; inverted postings index, and zero-invalidation ICS turn folding (`ICM-1/2/5`)
;;; extracted from `context-folding.ss` in Vyzo Gerbil Scheme style (`< 440` LOC).

(import (only-in :std/list/list filter)
        (only-in :clan/poo/object .@ .o)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
                 ChatContextPrefillSpec.)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ChatIcsKvMemorySpec.
                 ics-delta-select-new-ids
                 ics-delta-candidate-salient?
                 ics-delta-preserve-turn0-mode)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-compress-core
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 str-find-sub)
        "ics-inverted-index.ss"
        "ics-multiturn-memory.ss")

(export
  (struct-out slot-emmu-org-gql-state)
  ics-utf8-skip-exact-encode-admissible?
  ics-salient-archive-bounded?
  slot-emmu-strip-thinking-trace
  slot-emmu-encode-turns-wire
  %emmu-spine32
  %emmu-ghost16
  %trim-leading-ws
  %term-hit-score
  %has-org-headlines?
  %extract-query-focus
  %plain-text->section-specs
  %coalesce-projected-specs
  %ensure-turn-ics-index!
  %collect-salient-archive-snips
  %fold-or-delta-turn-via-ics!)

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

;; Strip stale reasoning traces from prior assistant turns (`<channel|>` / `</think>`).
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

;; Extract focused query block from the trailing heading/paragraph (`### `, `## `, or `\n\n`).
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

;; Collect up to `max-snips` (`<= 3`) salient archived sections (`<= max-chars` total).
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

;; Zero-invalidation ICS turn folding & append-only delta mounting (`ICM-1/2/5`).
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
            (let* ((prefolded? (ics-has-hierarchical-canonical-prefix? body))
                   (focal-s2-ids
                     (if prefolded?
                       (let lp ((xs specs) (acc '()))
                         (if (null? xs) (reverse acc)
                           (let* ((sp  (car xs))
                                  (sid (ics-org-element-section-spec-id sp))
                                  (st2 (fx= (ics-org-element-section-spec-emmu-stratum sp) 2))
                                  (hi-rk? (fx>= (ics-org-element-section-spec-c4-rank sp) 20))
                                  (raw (ics-org-element-section-spec-raw-text sp))
                                  (unf? (let ((p (str-find-sub raw ":unfold:"))) (and (fixnum? p) (fx>= p 0)))))
                             (if (or st2 hi-rk? unf?)
                               (lp (cdr xs) (cons sid acc))
                               (lp (cdr xs) acc)))))
                       '()))
                   (base-seeds (if (pair? focal-s2-ids)
                                 (append focal-s2-ids (filter (lambda (x) (not (member x focal-s2-ids))) pos-s))
                                 (if (pair? pos-s) pos-s (list last-sid))))
                   (seeds (if (and is-active-turn? (not (member last-sid base-seeds)))
                            (append base-seeds (list last-sid))
                            base-seeds))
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
                       (joined  (if (and is-active-turn? (fx> (string-length qfocus) 0)
                                         (not (str-find-sub joined0 qfocus)))
                                  (string-append joined0 "\n" qfocus)
                                  joined0)))
                  (when (fx< (hash-length cache-ht) 64)
                    (hash-put! cache-ht fkey (vector mounted joined folded pct ancs)))
                  (ics-branch-mounted-reset! ws ckey mounted)
                  (values joined "" folded pct ancs 'cold-fold))))))))))
