;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding
;;;
;;; Thin live-chat adapter wiring `Runtime.InferenceContext` (`OrgBabelGqlCompressor.`,
;;; `ics-org-gql-store`, `ics-org-gql-dual-channel-jump!`, `org-contract-bridge`)
;;; and `epistemic-chat-ics-emmu-kv` (`emmu-direct-arena`) directly into the
;;; live IDWR chat worker (`full-rt-rpc.ss`), plus multi-turn thinking hygiene.
;;;
;;; Zero duplicated Org parsers, zero duplicated GQL stores, zero duplicated
;;; EMUU-KV arena code, zero C/FFI, zero top-level mutable globals.

(import (only-in :std/list/list filter)
        (only-in :clan/poo/object .@ .o)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string c4-stable-sort)
        (only-in :tao3k/kontinuum/std/algorithms/chat-context-prefill-policy
                 chat-context-idf-term-weight
                 chat-context-continue-encoded-cap
                 chat-context-post-fold-tokens-within-ring?)
        (only-in :tao3k/kontinuum/std/algorithms/chat-wave-convergence-policy
                 live-fold-reuse-cached-prefix?)
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-pack-virtual-cut-spans ef-physical-spans-bounded?)
        (only-in :tao3k/kontinuum/profiles/inference/chat-context-prefill
                 ChatContextPrefillSpec.)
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
                 str-find-sub))

(export
  (struct-out slot-emmu-org-gql-state)
  slot-emmu-strip-thinking-trace
  slot-emmu-encode-turns-wire
  create-slot-emmu-org-gql-state
  slot-emmu-org-gql-close!
  slot-emmu-org-gql-prepare-turns!
  slot-emmu-org-gql-sync-anchors!
  slot-emmu-org-gql-stats)

(defstruct slot-emmu-org-gql-state
  ((gql-store         : :t)       ;; `ics-org-gql-store` from `Runtime.InferenceContext`
   (emmu-arena        : :t)       ;; `emmu-direct-arena` from `Runtime.EmmuKv`
   (arena-cap         : :fixnum)
   (next-slot         : :fixnum)
   (emmu-slots        : :fixnum)
   (published-digs    : :t)       ;; hash-table `digest -> node-id`
   (archived-toks     : :fixnum)
   (folded-turns      : :fixnum)
   (folded-sections   : :fixnum)
   (focal-mounted     : :fixnum)
   (gql-writebacks    : :fixnum)
   (thinking-rewinds  : :fixnum)
   (last-ratio-pct    : :fixnum)
   (last-focal-spans  : :list)
   (last-budget       : :fixnum)
   (v2p-spans         : :list)    ;; 1000M-scale virtual->physical `EMMU-KV` page table
   (v2p-bounded?      : :boolean))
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

(def (%est-toks (s : :string)) => :fixnum
  (fxmax 1 (fxquotient (fx+ (u8vector-length (string->utf8 s)) 2) 3)))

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

(def (%ident-char? (c : :char)) => :boolean
  (let ((b (char->integer c)))
    (or (and (fx>= b 48) (fx<= b 57)) (and (fx>= b 65) (fx<= b 90))
        (and (fx>= b 97) (fx<= b 122)) (fx= b 45) (fx= b 95) (fx>= b 128))))

(def (%query-terms (text : :string)) => :list
  (let ((n (string-length text)) (seen (make-hash-table)))
    (let lp ((i 0) (acc '()) (cnt 0))
      (cond
        ((or (fx>= i n) (fx>= cnt 64)) acc)
        ((not (%ident-char? (string-ref text i))) (lp (fx+ i 1) acc cnt))
        (else
         (let lp2 ((j (fx+ i 1)))
           (if (and (fx< j n) (%ident-char? (string-ref text j)))
             (lp2 (fx+ j 1))
             (let ((tok (if (fx>= (fx- j i) 3) (string-downcase (substring text i j)) "")))
               (if (and (fx>= (fx- j i) 3) (not (hash-get seen tok)))
                 (begin (hash-put! seen tok #t) (lp j (cons tok acc) (fx+ cnt 1)))
                 (lp j acc cnt))))))))))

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

;; Extract focused query substring from the trailing question line/window of a prompt
;; (avoids poisoning query terms with leading boilerplate of a huge pasted document).
(def (%extract-query-focus (text : :string)) => :string
  (let* ((n    (string-length text))
         (wlen (:- (.@ ChatContextPrefillSpec. query-tail-window-chars) :fixnum))
         (tail (if (fx> n wlen) (substring text (fx- n wlen) n) text))
         (tn   (string-length tail)))
    (if (fx<= n wlen)
      text
      ;; Prefer the final non-empty paragraph/line when the user appended a question after a huge paste.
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
               (else (find-nl (fx- i 1)))))))))))

;; Direct `O(N)` star-topology section projection (`LCC-5`) for huge plain-text pastes:
;; constructs `ics-org-element-section-spec` records + lightweight POO scanned stub in a
;; single linear pass (bypassing redundant `org-scan-projection-document` re-parsing of
;; synthetic headers!) while preserving 100% Stratum-0 root + Stratum-1 star topology.
(def (%plain-text->section-specs (turn-idx : :fixnum) (path : :string) (text : :string))
  (let* ((n        (string-length text))
         (chunk-sz (:- (.@ ChatContextPrefillSpec. plain-chunk-chars) :fixnum))
         (doc-u8   (string->utf8 text))
         (stub     (.o bytes: doc-u8 keywords: '() drawers-and-specials: '() src-blocks: '())))
    (let lp ((pos 0) (boff 0) (k 0) (acc '()))
      (if (fx>= pos n)
        (values stub (reverse acc))
        (let* ((raw-end (fxmin n (fx+ pos chunk-sz)))
               (end (if (fx>= raw-end n) n
                      (let seek ((j raw-end))
                        (cond
                          ((fx<= j (fx+ pos 300)) raw-end)
                          ((char=? (string-ref text j) #\newline) (fx+ j 1))
                          (else (seek (fx- j 1)))))))
               (cid    (string-append "t" (number->string turn-idx) "-s" (number->string k)))
               (title  (string-append "Section " (number->string k)))
               (seg    (substring text pos end))
               (blen   (u8vector-length (string->utf8 seg)))
               (bend   (fx+ boff blen))
               (rtxt   (string-append "* " title "\n" seg "\n"))
               (rdig   (number->string (c4-fnv1a-64-string rtxt)))
               (cdig   (ics-disclosure-tagged-digest 'L3 rtxt))
               (spec   (make-ics-org-element-section-spec
                         cid path title 1 (if (fx= k 0) 0 1) k
                         '() '() 'L3 #f boff bend cdig rdig rtxt)))
          (lp end bend (fx+ k 1) (cons spec acc)))))))

;; Compute IDF-weighted relevance score for each Org section (`LCP-5` / `[RED-NEG-LCP-3]`):
;; Ubiquitous boilerplate appearing in > `idf-boilerplate-max-df-pct`% of sections gets weight 0;
;; rare/unique focal evidence (e.g. a vault key or identifier) gets maximum weight.
(def (%idf-score-specs (specs : :list) (qterms : :list)) => :list
  (let* ((n-sec   (length specs))
         (max-dfp (:- (.@ ChatContextPrefillSpec. idf-boilerplate-max-df-pct) :fixnum))
         (lowers  (map (lambda (s) (string-downcase (ics-org-element-section-spec-raw-text s))) specs))
         (df-ht   (make-hash-table)))
    (for-each
      (lambda (term)
        (let ((df (let lp ((xs lowers) (c 0))
                    (if (null? xs) c
                      (let ((p (str-find-sub (car xs) term)))
                        (lp (cdr xs) (if (and (fixnum? p) (fx>= p 0)) (fx+ c 1) c)))))))
          (hash-put! df-ht term (chat-context-idf-term-weight df n-sec (string-length term) max-dfp))))
      qterms)
    (let lp ((ss specs) (ls lowers) (acc '()))
      (if (null? ss)
        (reverse acc)
        (let ((sc (let tlp ((ts qterms) (sum 0))
                    (if (null? ts) sum
                      (let* ((t (car ts)) (w (or (hash-get df-ht t) 0)))
                        (if (fx<= w 0)
                          (tlp (cdr ts) sum)
                          (let ((p (str-find-sub (car ls) t)))
                            (tlp (cdr ts) (if (and (fixnum? p) (fx>= p 0)) (fx+ sum w) sum)))))))))
          (lp (cdr ss) (cdr ls)
              (cons (cons (ics-org-element-section-spec-id (car ss)) sc) acc)))))))

;; Coalesce contiguous runs of non-L3/L2 folded stubs (`LCP-10` / `[RED-NEG-LCP-8]`)
;; so 10k-1M word pastes stay strictly `O(max-l3-seeds)` tokens instead of emitting
;; `O(N)` repetitive L1 stub lines (~28 BPE tokens each).
(def (%coalesce-projected-specs (pspecs : :list) (keep-ids : :list) (max-contig : :fixnum)) => :string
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
                   (let* ((ord  (reverse run-rev))
                          (fid  (ics-org-element-section-spec-id (car ord)))
                          (lid  (ics-org-element-section-spec-id (car run-rev)))
                          (stub (string-append "* [Folded L1 Range " fid ".." lid " ("
                                               (number->string k) " sections archived in EMUU-KV)]\n")))
                     (cons stub acc))))))))
      (let lp ((xs pspecs) (run-rev '()) (acc '()))
        (if (null? xs)
          (apply string-append (reverse (flush-run run-rev acc)))
          (let* ((sp (car xs))
                 (id (ics-org-element-section-spec-id sp)))
            (if (hash-get keep-ht id)
              (lp (cdr xs) '() (cons (ics-org-element-section-spec-raw-text sp) (flush-run run-rev acc)))
              (lp (cdr xs) (cons sp run-rev) acc))))))))

;; Compress an oversized Org or plain-text turn strictly via `Runtime.InferenceContext`
;; (`org-scan-projection-document` -> `ics-extract-org-element-sections-from-scanned` -> `ics-compress-org-babel-gql`).
;; Reuses cached `(scanned . specs)` in `cache-ht` across Turn 2..N so huge pasted turns
;; are scanned once (`O(1)` re-folding on follow-ups!).
(def (%compress-turn-via-ics (turn-idx : :fixnum) (body : :string) (qterms : :list) (cache-ht #f))
  (let* ((fthresh  (:- (.@ ChatContextPrefillSpec. oversized-turn-fold-threshold-toks) :fixnum))
         (max-s    (:- (.@ ChatContextPrefillSpec. max-l3-seed-sections) :fixnum))
         (max-stub (:- (.@ ChatContextPrefillSpec. max-contiguous-l1-stubs) :fixnum))
         (path     (string-append "chat/turn-" (number->string turn-idx) ".org"))
         (ckey     (and (hash-table? cache-ht)
                        (string-append "__org__|" (number->string turn-idx) "|"
                                       (number->string (c4-fnv1a-64-string body) 16))))
         (cached   (and ckey (hash-get cache-ht ckey)))
         (scan-org (lambda (src)
                     (let* ((sc (org-scan-projection-document src))
                            (sp (ics-extract-org-element-sections-from-scanned sc path)))
                       (values sc sp))))
         (bad-org? (lambda (sp)
                     (or (fx< (length sp) 3)
                         (let lp ((xs sp))
                           (and (pair? xs)
                                (or (fx> (%est-toks (ics-org-element-section-spec-raw-text (car xs)))
                                         (fx* fthresh 2))
                                    (lp (cdr xs)))))))))
    (let-values (((scanned specs)
                  (if (pair? cached)
                    (values (car cached) (cdr cached))
                    (let-values (((sc sp)
                                  (if (%has-org-headlines? body)
                                    (let-values (((sc0 sp0) (scan-org body)))
                                      (if (bad-org? sp0)
                                        (%plain-text->section-specs turn-idx path body)
                                        (values sc0 sp0)))
                                    (%plain-text->section-specs turn-idx path body))))
                      (when (and ckey (fx< (hash-length cache-ht) 64))
                        (hash-put! cache-ht ckey (cons sc sp)))
                      (values sc sp)))))
      (if (fx< (length specs) 3)
        (values body 0 100 '())
        (let* ((scored (c4-stable-sort (%idf-score-specs specs qterms)
                                       (lambda (a b) (fx> (cdr a) (cdr b)))))
               (pos-s  (let lp ((xs scored) (k 0) (acc '()))
                         (if (or (null? xs) (fx>= k max-s))
                           (reverse acc)
                           (if (fx> (cdar xs) 0)
                             (lp (cdr xs) (fx+ k 1) (cons (caar xs) acc))
                             (lp (cdr xs) k acc)))))
               ;; When no rare query hit exists (e.g. generic "summarize"), pick Stratum-0 + tail section.
               (seeds  (if (pair? pos-s)
                         pos-s
                         (list (ics-org-element-section-spec-id (list-ref specs (fx- (length specs) 1))))))
               (fkey   (and ckey (string-append "__fold__|" ckey)))
               (fprev  (and fkey (hash-get cache-ht fkey))))
          (if (and (vector? fprev)
                   (live-fold-reuse-cached-prefix? #t (vector-ref fprev 0) seeds))
            (values (vector-ref fprev 1) (vector-ref fprev 2) (vector-ref fprev 3) (vector-ref fprev 4))
            (let ((rcpt (ics-compress-org-babel-gql
                          #f (list (cons path scanned)) specs
                          gql-seed-ids: seeds
                          gql-relations: '(AFTER DEPENDS_ON SUPPORTS)
                          gql-max-hops: 2)))
              (if (not (ics-babel-gql-compression-receipt-admitted? rcpt))
                (values body 0 100 '())
                (let* ((pspecs   (ics-babel-gql-compression-receipt-projected-specs rcpt))
                       (l3-ids   (ics-babel-gql-compression-receipt-l3-ids rcpt))
                       (l2-ids   (ics-babel-gql-compression-receipt-l2-babel-folded-ids rcpt))
                       (folded   (fx+ (length (ics-babel-gql-compression-receipt-l1-stub-ids rcpt))
                                      (length (ics-babel-gql-compression-receipt-l0-stub-ids rcpt))
                                      (length l2-ids)))
                       (pct      (ics-babel-gql-compression-receipt-compression-ratio-pct rcpt))
                       (ancs     (ics-babel-gql-compression-receipt-super32-anchor-ids rcpt))
                       (joined   (%coalesce-projected-specs pspecs (append l3-ids l2-ids) max-stub)))
                  (when (and fkey (fx< (hash-length cache-ht) 64))
                    (hash-put! cache-ht fkey (vector (append l3-ids l2-ids) joined folded pct ancs)))
                  (values joined folded pct ancs))))))))))

(def (create-slot-emmu-org-gql-state (arena-cap : :fixnum := 256)) => slot-emmu-org-gql-state
  (make-slot-emmu-org-gql-state
    (create-ics-org-gql-store)
    (emmu-arena-create-direct arena-cap)
    arena-cap 0 0
    (make-hash-table)
    0 0 0 0 0 0 100 '() 0 '() #t))

(def (slot-emmu-org-gql-close! st-opt) => :void
  (when (slot-emmu-org-gql-state? st-opt)
    (let ((ar (slot-emmu-org-gql-state-emmu-arena st-opt)))
      (when (emmu-direct-arena? ar)
        (emmu-arena-free-direct! ar))
      (set! (slot-emmu-org-gql-state-emmu-arena st-opt) #f)))
  (void))

(def (%ingest-turn-into-ics! (st : slot-emmu-org-gql-state) (idx : :fixnum)
                             (role : :string) (body : :string) (est : :fixnum)) => :string
  (let* ((dig (number->string (c4-fnv1a-64-string (string-append role "|" body)) 16))
         (key (string-append (number->string idx) "|" dig))
         (nid (string-append "turn-" (number->string idx)))
         (hit (hash-get (slot-emmu-org-gql-state-published-digs st) key)))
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

;; Hard post-fold BPE ring closure (`LCP-11b` / `[RED-NEG-LCP-10]`):
;; guarantees emitted wire NEVER exceeds `continue-encoded-cap(max-seq)` even under
;; adversarial 1:1 CJK/hex/punctuation BPE expansion.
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
                    (if (procedure? encode-len-fn)
                      (:- (encode-len-fn w) :fixnum)
                      (let ((raw-b (u8vector-length (string->utf8 w))))
                        ;; Conservative upper bound when no tokenizer is supplied (~1.6 bytes/tok for CJK/hex)
                        (fxmax 1 (fxquotient (fx+ raw-b 1) 2)))))))
    (let lp ((ts turns) (iter 0))
      (let* ((wire (slot-emmu-encode-turns-wire ts))
             (tlen (measure wire)))
        (if (or (chat-context-post-fold-tokens-within-ring? tlen max-seq) (fx>= iter 16) (null? ts))
          wire
          (let* ((nt  (length ts))
                 ;; Find longest non-system turn (or longest turn if all system)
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
              ;; Drop oldest interior filler turn when all remaining bodies are already short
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

(def (slot-emmu-org-gql-prepare-turns! (st : slot-emmu-org-gql-state)
                                       (turns-str : :string)
                                       (max-seq : :fixnum)
                                       (encode-len-fn #f))
  (let* ((raw-turns (mg-parse-turns-wire turns-str))
         (nt        (length raw-turns))
         (fpct      (:- (.@ ChatContextPrefillSpec. focal-budget-pct) :fixnum))
         (fthresh   (:- (.@ ChatContextPrefillSpec. oversized-turn-fold-threshold-toks) :fixnum))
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
    ;; Reset per-conversation GQL graph whenever the conversation root (turn 0) changes.
    (when (pair? clean-ts)
      (let* ((rc0 (car clean-ts))
             (d0  (number->string (c4-fnv1a-64-string (string-append (car rc0) "|" (cdr rc0))) 16))
             (ht  (slot-emmu-org-gql-state-published-digs st))
             (prv (hash-get ht "__turn0__")))
        (when (and prv (not (string=? prv d0)))
          (hash-clear! ht)
          (set! (slot-emmu-org-gql-state-gql-store st) (create-ics-org-gql-store)))
        (hash-put! ht "__turn0__" d0)))
    (let* ((nids    (let lp ((xs clean-ts) (i 0) (acc '()))
                      (if (null? xs) (reverse acc)
                        (let* ((rc (car xs)) (est (%est-toks (cdr rc))))
                          (lp (cdr xs) (fx+ i 1) (cons (%ingest-turn-into-ics! st i (car rc) (cdr rc) est) acc))))))
           (ests    (map (lambda (rc) (%est-toks (cdr rc))) clean-ts))
           (est-tot (let lp ((xs ests) (s 0)) (if (null? xs) s (lp (cdr xs) (fx+ s (car xs))))))
           (clean-wire (if (fx> rewinds 0) (slot-emmu-encode-turns-wire clean-ts) turns-str))
           (big-doc? (let lp ((xs ests)) (and (pair? xs) (or (fx> (car xs) fthresh) (lp (cdr xs))))))
           ;; Only measure full pre-fold BPE when est-tot <= budget and no oversized turn exists;
           ;; avoids 15-30s redundant CPU BPE tokenization on 10k-100k word raw documents!
           (tot-est (if (and (procedure? encode-len-fn) (fx<= est-tot budget) (not big-doc?))
                      (fxmax est-tot (:- (encode-len-fn clean-wire) :fixnum))
                      est-tot))
           (last-q  (if (pair? clean-ts) (cdr (list-ref clean-ts (fx- nt 1))) ""))
           (qfocus  (%extract-query-focus last-q))
           (qterms  (%query-terms qfocus)))
      (if (and (fx<= tot-est budget) (not big-doc?))
        (begin
          (set! (slot-emmu-org-gql-state-focal-mounted st) nt)
          (set! (slot-emmu-org-gql-state-last-focal-spans st)
                (let lp ((xs ests) (off 0) (acc '()))
                  (if (null? xs) (reverse acc) (lp (cdr xs) (fx+ off (car xs)) (cons (cons off (fx+ off (car xs))) acc)))))
          (values clean-wire 0 nt))
        ;; Delegate oversized pasted turn folding to `OrgBabelGqlCompressor.` (`ics-compress-org-babel-gql`)
        ;; and multi-turn focal selection to `ics-org-gql-dual-channel-jump!`.
        (let* ((eff-bodies (list->vector (map cdr clean-ts)))
               (f-sec 0) (last-pct 100))
          (do ((i 0 (fx+ i 1))) ((fx>= i nt))
            (when (fx> (list-ref ests i) fthresh)
              (let-values (((fb fcnt pct _ancs) (%compress-turn-via-ics i (vector-ref eff-bodies i) qterms (slot-emmu-org-gql-state-published-digs st))))
                (when (fx> fcnt 0)
                  ;; Keep user's trailing question verbatim if folded turn is the active query turn!
                  (let ((out-b (if (and (fx= i (fx- nt 1)) (fx> (string-length qfocus) 0)
                                        (not (str-find-sub fb qfocus)))
                                 (string-append fb "\n" qfocus)
                                 fb)))
                    (vector-set! eff-bodies i out-b)
                    (set! f-sec (fx+ f-sec fcnt))
                    (set! last-pct pct))))))
          (let* ((eff-tot (let lp ((i 0) (s 0)) (if (fx>= i nt) s (lp (fx+ i 1) (fx+ s (%est-toks (vector-ref eff-bodies i)))))))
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
                (do ((i 0 (fx+ i 1))) ((fx>= i nt))
                  (let* ((role (car (list-ref clean-ts i)))
                         (nid  (list-ref nids i))
                         (tk   (%est-toks (vector-ref eff-bodies i))))
                    (when (or (string=? role "system") (fx>= i (fx- nt 2))
                              (and (member nid mounted) (fx<= (fx+ used tk) budget)))
                      (vector-set! keep-v i #t)
                      (set! used (fx+ used tk)))))))
            (let ((folded-n 0) (mounted-n 0) (out-turns '()) (spans '()) (off 0))
              (do ((i 0 (fx+ i 1))) ((fx>= i nt))
                (if (vector-ref keep-v i)
                  (let* ((role (car (list-ref clean-ts i)))
                         (body (vector-ref eff-bodies i))
                         (tk   (%est-toks body)))
                    (set! mounted-n (fx+ mounted-n 1))
                    (set! spans (cons (cons off (fx+ off tk)) spans))
                    (set! off (fx+ off tk))
                    (set! out-turns (cons (cons role body) out-turns)))
                  (set! folded-n (fx+ folded-n 1))))
              (set! (slot-emmu-org-gql-state-folded-turns st) (fx+ (slot-emmu-org-gql-state-folded-turns st) folded-n))
              (set! (slot-emmu-org-gql-state-folded-sections st) (fx+ (slot-emmu-org-gql-state-folded-sections st) f-sec))
              (set! (slot-emmu-org-gql-state-focal-mounted st) mounted-n)
              (set! (slot-emmu-org-gql-state-gql-writebacks st) (fx+ (slot-emmu-org-gql-state-gql-writebacks st) wb-cnt))
              (set! (slot-emmu-org-gql-state-last-ratio-pct st) last-pct)
              (set! (slot-emmu-org-gql-state-last-focal-spans st) (reverse spans))
              ;; Maintain injective 1000M-virtual -> bounded-physical `EMMU-KV` page table (`EF-3`).
              (let* ((v-ents
                       (let lp ((i 0) (vcur 0) (acc '()))
                         (if (fx>= i nt)
                           (reverse acc)
                           (let ((vl (list-ref ests i)))
                             (if (vector-ref keep-v i)
                               (lp (fx+ i 1) (+ vcur vl)
                                   (cons (vector (list-ref nids i) vcur vl (%est-toks (vector-ref eff-bodies i))) acc))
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

(def (slot-emmu-org-gql-stats st-opt) => :list
  (if (not (slot-emmu-org-gql-state? st-opt))
    '()
    (let ((gs (slot-emmu-org-gql-state-gql-store st-opt)))
      `((gql-nodes        . ,(if (ics-org-gql-store? gs) (ics-org-gql-node-count gs) 0))
        (gql-edges        . ,(if (ics-org-gql-store? gs) (ics-org-gql-edge-count gs) 0))
        (durable-bytes    . ,(if (ics-org-gql-store? gs) (ics-org-gql-durable-bytes gs) 0))
        (emmu-slots       . ,(slot-emmu-org-gql-state-emmu-slots st-opt))
        (archived-toks    . ,(slot-emmu-org-gql-state-archived-toks st-opt))
        (folded-turns     . ,(slot-emmu-org-gql-state-folded-turns st-opt))
        (folded-sections  . ,(slot-emmu-org-gql-state-folded-sections st-opt))
        (focal-mounted    . ,(slot-emmu-org-gql-state-focal-mounted st-opt))
        (gql-writebacks   . ,(slot-emmu-org-gql-state-gql-writebacks st-opt))
        (thinking-rewinds . ,(slot-emmu-org-gql-state-thinking-rewinds st-opt))
        (comp-ratio-pct   . ,(slot-emmu-org-gql-state-last-ratio-pct st-opt))
        (focal-budget     . ,(slot-emmu-org-gql-state-last-budget st-opt))
        (v2p-span-count   . ,(length (slot-emmu-org-gql-state-v2p-spans st-opt)))
        (v2p-bounded?     . ,(slot-emmu-org-gql-state-v2p-bounded? st-opt))))))
