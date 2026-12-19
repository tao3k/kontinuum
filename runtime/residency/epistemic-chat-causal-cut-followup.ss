;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-causal-cut-followup
;;;
;;; 1000M-Scale `EMMU-KV` Virtual-to-Physical Page Table, 5-Axis Active-Cut Keying,
;;; Multi-Turn Follow-Up Live-Append KV Continuation, and Bounded Episodic Memory
;;; Coordinator (`EpistemicCausalCutFollowUpManager.`).
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/InferenceContextSystem/EmmuKv1000mFollowUpAndCausalCutSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsEmmuKv1000mFollowUpSpec.lean`
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO `eval`,
;;; ZERO hardcoded model/token constants.

(import (only-in :clan/poo/object .def .@)
        (only-in :std/string/misc string-join)
        :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/std/lease/persistent-branch-kv-packstore-closure
        (only-in :tao3k/kontinuum/std/lease/tight-moe-zero-spill-and-title-cold-subslice
                 nd8-pure-attn-cut-coalesce-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
                 expert-fnv64-string)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-set-certificate!)
        (only-in :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
                 topic-lifecycle-hydrate-sediment!
                 topic-lifecycle-save-sediment!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 trace-jit-model-fingerprint-from-graph)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 coerce-information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
                 make-folded-cut-prefix-entry sf-tok-cache-key)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss"
        "holographic-branch-kv-packstore.ss"
        "holographic-branch-kv-cache.ss")

(export
  (struct-out epistemic-followup-turn-record)
  (struct-out epistemic-followup-state)
  epistemic-followup-state-create
  epistemic-followup-make-5axis-key
  epistemic-followup-build-v2p-map
  epistemic-followup-sync-mounted-cut!
  epistemic-followup-encode-live-append-delta!
  epistemic-followup-augment-cross-cut-prompt
  epistemic-followup-collect-cut-text
  epistemic-followup-sync-pdrv-certificate!
  epistemic-followup-post-turn-quiescent-promote!
  epistemic-followup-trace-scope-digest
  epistemic-followup-tokenize-sections!
  epistemic-followup-prefill-sections-coalesced!
  epistemic-followup-attach-packstore!
  epistemic-followup-save-sediment!
  epistemic-followup-record-turn!
  epistemic-followup-reset-live!
  epistemic-followup-advance-epoch-if-clean!
  epistemic-followup-compute-dred-blast
  epistemic-followup-build-admitted-node-and-edges
  epistemic-followup-record-branch-invalidation!
  epistemic-followup-stats
  EpistemicCausalCutFollowUpManager.)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct epistemic-followup-turn-record
  ((turn-idx    : :fixnum)
   (cut-ids     : :list)
   (prompt-text : :string)
   (reply-text  : :string)
   (cut-epoch   : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-followup-state
  ((active-cut-key-opt          : :t)       ;; `#f` or `ef-cut-cache-key` (5-axis isolation)
   (v2p-spans                   : :list)    ;; list of `ef-virtual-phys-span` (1000M -> physical KV)
   (live-dialogue-pos           : :fixnum)
   (live-dialogue-tokens        : :list)
   (follow-up-turn-count        : :fixnum)
   (episodic-turns              : :list)    ;; bounded `<= max-episodic-turns` oldest-first
   (max-episodic-turns          : :fixnum)
   (swa-ceiling                 : :fixnum)  ;; `0` = no SWA limit; `> 0` = model `swa-window`
   (framing-cache               : :t)       ;; `#f` or `(enable-thinking? . (mid-toks . tail-toks))`
   ;; Telemetry
   (live-append-hits            : :fixnum)
   (ceiling-rollbacks           : :fixnum)
   (cross-cut-memory-injects    : :fixnum)
   (cross-cut-memory-skips      : :fixnum)
   (pdrv-cert-syncs             : :fixnum)
   (quiescent-promotes          : :fixnum)
   (selective-branch-preserves  : :fixnum)
   (selective-branch-evictions  : :fixnum)
   (packstore-dir-opt           : :t)
   (sediment-path-opt           : :t)
   (recurrent-coalesce-waves    : :fixnum)
   (l1-base-hits                : :fixnum)
   (l1-base-persists            : :fixnum))
  transparent: #t
  final: #t)

(def (epistemic-followup-state-create
       topo-opt
       max-episodic-turns: (max-ep : :fixnum := +ef-default-max-episodic-turns+))
  => epistemic-followup-state
  (let ((swa-c (if (and (ics-gpu-topology? topo-opt)
                        (fx> (ics-gpu-topology-n-swa-layers (:- topo-opt ics-gpu-topology)) 0))
                 (ics-gpu-topology-swa-window (:- topo-opt ics-gpu-topology))
                 0)))
    (make-epistemic-followup-state
      #f '() 0 '() 0 '() (fxmax 1 max-ep) swa-c #f 0 0 0 0 0 0 0 0 #f #f 0 0 0)))

(def (epistemic-followup-make-5axis-key
       (bkey : hc-branch-kv-key)
       (tenant : ics-tenant-scope)) => ef-cut-cache-key
  (make-ef-cut-cache-key
    (hc-branch-kv-key-cut-digest bkey)
    (hc-branch-kv-key-fold-mask-digest bkey)
    (hc-branch-kv-key-corpus-epoch bkey)
    (ics-tenant-domain-tag-u32 tenant)
    (hc-branch-kv-key-cert-digest bkey)))

;; Construct the injective 1000M-virtual -> bounded-physical `EMMU-KV` page table
;; for the mounted Org causal cut (`EF-3`). Returns `(values spans bounded?)`.
(def (epistemic-followup-build-v2p-map
       (idx : epistemic-org-graph-index)
       (mounted-entries : :list)
       (max-phys-seq : :fixnum))
  (using (ix idx :- epistemic-org-graph-index)
    (let lp ((xs mounted-entries) (prev-p 0) (v-cursor 0) (acc '()))
      (if (null? xs)
        (let-values (((spans _tot) (ef-pack-virtual-cut-spans (reverse acc) 0)))
          (values spans (ef-physical-spans-bounded? spans max-phys-seq)))
        (let* ((e    (car xs))
               (sid  (:- (car e) :string))
               (endp (:- (cdr e) :fixnum))
               (plen (fxmax 0 (fx- endp prev-p)))
               (rk   (hash-ref ix.id->rank sid #f))
               (nd   (and rk (vector-ref ix.nodes-vec rk)))
               (vlen (if nd (max 1 (quotient (+ (epistemic-org-node-raw-bytes nd) 3) 4)) plen))
               (vst  (if (fixnum? rk) (* rk (max 1 vlen)) v-cursor)))
          (lp (cdr xs) endp (+ vst vlen)
              (cons (vector sid vst vlen plen) acc)))))))

(def (%list-index-subseq (hay : :list) (ndl : :list))
  (let ((hlen (length hay)) (nlen (length ndl)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((cur hay) (idx 0))
        (cond
          ((fx> (fx+ idx nlen) hlen) #f)
          ((let eq-lp ((a cur) (b ndl))
             (cond ((null? b) #t)
                   ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (eq-lp (cdr a) (cdr b)))
                   (else #f)))
           idx)
          (else (lp (cdr cur) (fx+ idx 1))))))))

(def (%list-slice (xs : :list) (lo : :fixnum) (hi : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '()))
    (cond
      ((or (null? cur) (fx>= i hi)) (reverse acc))
      ((fx>= i lo) (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))
      (else (lp (cdr cur) (fx+ i 1) acc)))))

;; Model-blind probe of exact inter-turn framing `(mid-toks . tail-toks)` (`0` hardcodes).
(def (%ensure-live-append-framing! (fs : epistemic-followup-state) sess (enable-thinking? : :boolean))
  (let ((hit (and (epistemic-followup-state-framing-cache fs)
                  (eq? (car (epistemic-followup-state-framing-cache fs)) enable-thinking?)
                  (cdr (epistemic-followup-state-framing-cache fs)))))
    (or hit
        (let* ((s1   "KONT_EF_ASST_SENTINEL_A")
               (s2   "KONT_EF_USER_SENTINEL_B")
               (wire (string-append "\x01;user\x02;hi\x01;assistant\x02;" s1 "\x01;user\x02;" s2))
               (full (model-session-encode-chat-tokens sess wire enable-thinking?))
               (t1   (model-session-encode-text sess s1))
               (t2   (model-session-encode-text sess s2))
               (i1   (%list-index-subseq full t1))
               (i2   (%list-index-subseq full t2)))
          (if (and i1 i2 (fx> i2 (fx+ i1 (length t1))))
            (let* ((mid  (%list-slice full (fx+ i1 (length t1)) i2))
                   (tail (%list-slice full (fx+ i2 (length t2)) (length full)))
                   (fr   (cons mid tail)))
              (set! (epistemic-followup-state-framing-cache fs) (cons enable-thinking? fr))
              fr)
            #f)))))

(def (%strip-wire-role (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx> n 0) (char=? (string-ref s 0) #\x01))
      (let lp ((i 1))
        (cond ((fx>= i n) s)
              ((char=? (string-ref s i) #\x02) (substring s (fx+ i 1) n))
              (else (lp (fx+ i 1)))))
      s)))

;; Encode ONLY the exact delta tokens `[unfed-reply-tail] + mid + user_tokens + tail`
;; for zero-re-prefill, zero-BPE-drift same-cut live-append follow-up (`EF-5`).
;; Returns `#f` if framing probe fails.
(def (epistemic-followup-encode-live-append-delta!
       (fs : epistemic-followup-state)
       sess
       (prompt-text : :string)
       (enable-thinking? : :boolean)
       (live-kv-pos : :fixnum := -1))
  (let ((fr (%ensure-live-append-framing! fs sess enable-thinking?)))
    (and fr
         (let* ((clean (%strip-wire-role prompt-text))
                (utoks (model-session-encode-text sess clean))
                (ltoks (epistemic-followup-state-live-dialogue-tokens fs))
                (llen  (length ltoks))
                (unfed (if (and (fx>= live-kv-pos 0) (fx< live-kv-pos llen))
                         (let lp ((xs ltoks) (k live-kv-pos))
                           (if (or (fx<= k 0) (null? xs)) xs (lp (cdr xs) (fx- k 1))))
                         '())))
           (append unfed (car fr) utoks (cdr fr))))))

(def (%truncate-str (s : :string) (max-c : :fixnum)) => :string
  (if (fx<= (string-length s) max-c)
    s
    (string-append (substring s 0 (fxmax 0 (fx- max-c 3))) "...")))

(def (%ef-anaphoric-cue-set)
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t))
      '("previous" "earlier" "prior" "above" "before" "compare" "contrast"
        "both" "recall" "remember" "mentioned" "discussed" "reconcile" "combine"))
    ht))

(def +ef-anaphoric-cues+ (%ef-anaphoric-cue-set))

(def (%ef-stopword-set)
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t))
      '("about" "according" "after" "again" "answer" "based" "could" "count"
        "describe" "document" "every" "explain" "fewer" "first" "limit"
        "maximum" "measure" "minimum" "other" "please" "question" "restate"
        "section" "should" "since" "state" "still" "their" "there" "these"
        "thing" "think" "those" "through" "under" "using" "where" "which"
        "while" "words" "would" "write"))
    ht))

(def +ef-stopwords+ (%ef-stopword-set))

(def (%ef-extract-words (s : :string) (min-len : :fixnum)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st -1) (acc '()))
      (if (fx>= i n)
        (if (and (fx>= st 0) (fx>= (fx- n st) min-len))
          (cons (string-downcase (substring s st n)) acc)
          acc)
        (let* ((ch  (string-ref s i))
               (ok? (or (and (char>=? ch #\a) (char<=? ch #\z))
                        (and (char>=? ch #\A) (char<=? ch #\Z))
                        (and (char>=? ch #\0) (char<=? ch #\9)))))
          (cond
            ((and ok? (fx< st 0)) (lp (fx+ i 1) i acc))
            ((and (not ok?) (fx>= st 0))
             (lp (fx+ i 1) -1
                 (if (fx>= (fx- i st) min-len)
                   (cons (string-downcase (substring s st i)) acc)
                   acc)))
            (else (lp (fx+ i 1) st acc))))))))

(def (%ef-word-set (s : :string) (min-len : :fixnum))
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t)) (%ef-extract-words s min-len))
    ht))

(def (epistemic-followup-collect-cut-text (cut-ids : :list) proj-ht raw-text-by-id) => :string
  (string-join
    (map (lambda (sid)
           (or (and (hash-table? proj-ht) (hash-ref proj-ht sid #f))
               (and (hash-table? raw-text-by-id) (hash-ref raw-text-by-id sid #f))
               ""))
         cut-ids)
    "\n"))

;; Cut-sufficient, defeat-fenced cross-cut episodic relevance gate (`EF-9`):
;;   - Drops every episodic turn intersecting `retired-ids` FIRST (`0` defeat leakage).
;;   - Skips injection (`0` noise tokens, `0` prefill bloat, exact Trace-JIT/memo reuse)
;;     whenever the query has zero anaphoric cues AND zero salient words outside `mounted-cut-text`.
;;   - Injects `<= 2` ultra-compact (`<= 48` chars) relevant turns ONLY when cross-turn
;;     memory is actually referenced or bridges a novel entity absent from the mounted cut.
(def (epistemic-followup-augment-cross-cut-prompt
       (fs : epistemic-followup-state)
       (prompt-text : :string)
       (retired-ids : :list)
       mounted-cut-text: (mounted-cut-text #f)) => :string
  (let* ((eps (epistemic-followup-state-episodic-turns fs))
         (kept (let lp ((xs eps) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let ((rec (:- (car xs) epistemic-followup-turn-record)))
                     (if (ef-branch-intersects-blast? (epistemic-followup-turn-record-cut-ids rec) retired-ids)
                       (lp (cdr xs) acc)
                       (lp (cdr xs) (cons rec acc))))))))
    (if (null? kept)
      prompt-text
      (let* ((clean   (%strip-wire-role prompt-text))
             (q-words (%ef-extract-words clean 4))
             (anaph?  (let lp ((ws q-words))
                        (cond ((null? ws) #f)
                              ((hash-key? +ef-anaphoric-cues+ (car ws)) #t)
                              (else (lp (cdr ws))))))
             (cut-ws  (if (and (string? mounted-cut-text) (fx> (string-length mounted-cut-text) 0))
                        (%ef-word-set mounted-cut-text 5)
                        #f))
             (novel-q (let lp ((ws q-words) (acc '()))
                        (if (null? ws)
                          acc
                          (let ((w (car ws)))
                            (if (and (fx>= (string-length w) 5)
                                     (not (hash-key? +ef-stopwords+ w))
                                     (or (not cut-ws) (not (hash-key? cut-ws w))))
                              (lp (cdr ws) (cons w acc))
                              (lp (cdr ws) acc))))))
             (scored  (map (lambda (rec)
                             (let* ((r  (:- rec epistemic-followup-turn-record))
                                    (ew (%ef-word-set
                                          (string-append (epistemic-followup-turn-record-prompt-text r)
                                                         " "
                                                         (epistemic-followup-turn-record-reply-text r))
                                          5))
                                    (sc (let slp ((ws novel-q) (n 0))
                                          (if (null? ws) n
                                            (slp (cdr ws) (if (hash-key? ew (car ws)) (fx+ n 1) n))))))
                               (cons sc r)))
                           kept))
             (best-ov (let lp ((xs scored) (m 0))
                        (if (null? xs) m (lp (cdr xs) (fxmax m (:- (caar xs) :fixnum)))))))
        (let-values (((mode n-inj) (ef-cross-cut-episodic-decision (length kept) anaph? best-ov 2)))
          (if (or (eq? mode 'cut-sufficient-skip) (fx<= n-inj 0))
            (begin
              (set! (epistemic-followup-state-cross-cut-memory-skips fs)
                (fx+ (epistemic-followup-state-cross-cut-memory-skips fs) 1))
              prompt-text)
            (let* ((chosen
                     (if (eq? mode 'novel-overlap-inject)
                       (let ((pos (let lp ((xs (reverse scored)) (acc '()))
                                    (if (or (null? xs) (fx>= (length acc) n-inj))
                                      (reverse acc)
                                      (if (fx> (:- (caar xs) :fixnum) 0)
                                        (lp (cdr xs) (cons (cdar xs) acc))
                                        (lp (cdr xs) acc))))))
                         (if (pair? pos) pos (let ((n (length kept))) (if (fx> n n-inj) (list-tail kept (fx- n n-inj)) kept))))
                       (let ((n (length kept))) (if (fx> n n-inj) (list-tail kept (fx- n n-inj)) kept))))
                   (lines (map (lambda (r)
                                 (let ((rec (:- r epistemic-followup-turn-record)))
                                   (string-append
                                     "T" (number->string (epistemic-followup-turn-record-turn-idx rec))
                                     ": " (%truncate-str (epistemic-followup-turn-record-reply-text rec) 48))))
                               chosen))
                   (body  (string-append
                            "Prior: " (string-join lines " | ")
                            "\n" clean)))
              (set! (epistemic-followup-state-cross-cut-memory-injects fs)
                (fx+ (epistemic-followup-state-cross-cut-memory-injects fs) 1))
              (if (and (fx> (string-length prompt-text) 0) (char=? (string-ref prompt-text 0) #\x01))
                (string-append "\x01;user\x02;" body)
                body))))))))

;; Synchronize `pre-wired-expert-slab-driver` with the caller's information certificate (`EF-10a`),
;; activating `WEG-22` cache-residency-invariant pruning & `ND-8a/8b` tight-MoE compaction!
(def (epistemic-followup-sync-pdrv-certificate! (fs : epistemic-followup-state) prog cert) => :fixnum
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      2
      (let* ((c    (coerce-information-certificate cert))
             (ck   (.@ c kind))
             (crk  (cond ((eq? ck 'zero-ulp-exact) 2)
                         ((eq? ck 'argmax-invariant) 1)
                         (else 0)))
             (trk  (ef-pdrv-cert-sync-target-rank #t crk #t))
             (tcer (cond ((fx>= trk 2) ZeroUlpExactCert.)
                         ((fx= trk 1)  ArgmaxInvariantCert.)
                         (else         BoundedKlCert.))))
        (pre-wired-expert-slab-driver-set-certificate! pdrv tcer)
        (set! (epistemic-followup-state-pdrv-cert-syncs fs)
          (fx+ (epistemic-followup-state-pdrv-cert-syncs fs) 1))
        trk))))

;; Quiescent turn-boundary Tier-1 Hot-Core promotion (`EF-10b` / `WEG-25`, `0` mid-turn stalls!).
(def (epistemic-followup-post-turn-quiescent-promote!
       (fs : epistemic-followup-state) prog (max-per-layer : :fixnum := 4)) => :fixnum
  (let ((n (epistemic-session-quiescent-promote-turn-end!
             prog (fxmin 4 (fxmax 1 max-per-layer)))))
    (when (fx> n 0)
      (set! (epistemic-followup-state-quiescent-promotes fs)
        (fx+ (epistemic-followup-state-quiescent-promotes fs) n)))
    n))

;; Depth-isolated `Trace-JIT` scope digest (`EF-12`).
(def (epistemic-followup-trace-scope-digest
       (cut-digest : :integer) (active-cut-len : :fixnum)
       (base-pos : :fixnum) (live-append? : :boolean)) => :integer
  (ef-trace-scope-digest cut-digest active-cut-len base-pos live-append?))

(def (%ef-list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n) (s32vector-set! v i (:- (car cur) :fixnum)) (lp (cdr cur) (fx+ i 1))))
    v))

;; Pure CPU memoized tokenization of projected `sec-data` sections (`< 0.5 ms`!).
;; Returns `(values sec-tok-list full-tokens prefix-meta total-len hits misses)`.
(def (epistemic-followup-tokenize-sections!
       sess (tok-cache-ht : :t) (sec-data : :list) (corpus-epoch : :fixnum)
       (start-pos : :fixnum := 0) (first-is-anchor? : :boolean := #t))
  (let lp ((xs sec-data) (first? first-is-anchor?) (pos start-pos)
           (stoks '()) (ftoks '()) (pmeta '()) (hits 0) (misses 0))
    (if (null? xs)
      (values (reverse stoks) (apply append (reverse ftoks)) (reverse pmeta) pos hits misses)
      (let* ((sv   (:- (car xs) :vector))
             (sid  (:- (vector-ref sv 0) :string))
             (fmsk (:- (vector-ref sv 1) :fixnum))
             (dig  (:- (vector-ref sv 2) :integer))
             (txt  (:- (vector-ref sv 5) :string))
             (ckey (sf-tok-cache-key sid fmsk dig corpus-epoch first?))
             (ctok (hash-ref tok-cache-ht ckey #f))
             (ts   (if ctok ctok
                     (let ((enc (if first? (ics-session-encode-anchor-tokens sess txt)
                                    (model-session-encode-text sess txt))))
                       (hash-put! tok-cache-ht ckey enc) enc)))
             (npos (fx+ pos (length ts))))
        (lp (cdr xs) #f npos
            (cons (vector sid fmsk dig ts npos) stoks)
            (cons ts ftoks)
            (cons (list sid fmsk dig corpus-epoch npos) pmeta)
            (if ctok (fx+ hits 1) hits)
            (if ctok misses (fx+ misses 1)))))))

;; `PB-4` Anchor-Fenced Recurrent Tail Coalescing + Pure-Attention Coalescing (`0-ULP` Exact!).
;; Returns `(values final-entries final-pos final-toks pf-spent hits misses)`.
(def (epistemic-followup-prefill-sections-coalesced!
       (fs : epistemic-followup-state)
       sess pool (tok-cache-ht : :t) (rem-d : :list) (kept-e : :list)
       (corpus-epoch : :fixnum) (lcp : :fixnum) (lcp-pos : :fixnum)
       (init-toks : :list) (has-gdn? : :boolean) (max-seq : :fixnum))
  (let-values (((sec-vs new-toks _pmeta end-pos hits misses)
                (epistemic-followup-tokenize-sections!
                  sess tok-cache-ht rem-d corpus-epoch lcp-pos (fx= lcp 0))))
    (let* ((sec-n   (length sec-vs))
           (plan    (pb-recurrent-tail-coalesce-plan has-gdn? lcp sec-n))
           (pf-tot  (fxmax 0 (fx- end-pos lcp-pos)))
           (run-pf! (lambda (toks npos)
                      (when (pair? toks)
                        (with-six-law-oopp-context
                          (lambda () (model-session-prefill-delta! sess (%ef-list->s32 toks) npos))
                          verify-track: +six-law-track-flat-strict-zero-ulp+
                          capturing-emmu-slab?: #t)))))
      (cond
        ((fx<= sec-n 0)
         (values kept-e lcp-pos init-toks 0 hits misses))
        ;; Pure-Attention coalesced single-wave prefill (`ND-8b`)
        ((and (not has-gdn?) (fx>= sec-n 2)
              (nd8-pure-attn-cut-coalesce-admissible? #f sec-n pf-tot lcp-pos max-seq))
         (run-pf! new-toks end-pos)
         (let ((new-e (map (lambda (v)
                             (make-folded-cut-prefix-entry
                               (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                               corpus-epoch (vector-ref v 4) -1))
                           sec-vs)))
           (values (append kept-e new-e) end-pos (append init-toks new-toks) pf-tot hits misses)))
        ;; `PB-4` Recurrent (`has-gdn? = #t`): Anchor-Fenced Tail Coalescing (`<= 2` waves, `1` if `lcp > 0`!)
        ((and has-gdn?
              (or (and (fx= lcp 0) (fx>= sec-n 3))
                  (and (fx> lcp 0) (fx>= sec-n 2))))
         (set! (epistemic-followup-state-recurrent-coalesce-waves fs)
           (fx+ (epistemic-followup-state-recurrent-coalesce-waves fs)
                (pb-recurrent-coalesce-plan-prefill-calls plan)))
         (let* ((split-anchor? (and (fx= lcp 0) (fx>= sec-n 3)))
                (anc-v   (and split-anchor? (car sec-vs)))
                (tail-vs (if split-anchor? (cdr sec-vs) sec-vs))
                (anc-e   (if anc-v
                           (let* ((ats  (vector-ref anc-v 3))
                                  (apos (vector-ref anc-v 4)))
                             (run-pf! ats apos)
                             (let ((asl (if (and pool (fx> apos 0)) (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1)))
                               (list (make-folded-cut-prefix-entry
                                       (vector-ref anc-v 0) (vector-ref anc-v 1) (vector-ref anc-v 2)
                                       corpus-epoch apos asl))))
                           '()))
                (tail-ts (apply append (map (lambda (v) (vector-ref v 3)) tail-vs))))
           (run-pf! tail-ts end-pos)
           (let* ((tip-sl (if (and pool (fx> end-pos 0)) (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1))
                  (tn     (length tail-vs))
                  (tail-e (let lp ((xs tail-vs) (i 0) (acc '()))
                            (if (null? xs) (reverse acc)
                              (let ((v (car xs)))
                                (lp (cdr xs) (fx+ i 1)
                                    (cons (make-folded-cut-prefix-entry
                                            (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                                            corpus-epoch (vector-ref v 4)
                                            (if (fx= (fx+ i 1) tn) tip-sl -1))
                                          acc)))))))
             (values (append kept-e anc-e tail-e) end-pos (append init-toks new-toks) pf-tot hits misses))))
        ;; Standard 1- or 2-section prefill with exact per-section snapshots
        (else
         (let lp ((xs sec-vs) (acc (reverse kept-e)))
           (if (null? xs)
             (values (reverse acc) end-pos (append init-toks new-toks) pf-tot hits misses)
             (let* ((v    (car xs))
                    (ts   (vector-ref v 3))
                    (npos (vector-ref v 4)))
               (run-pf! ts npos)
               (let ((gsl (if (and has-gdn? pool (fx> npos 0)) (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1)))
                 (lp (cdr xs)
                     (cons (make-folded-cut-prefix-entry
                             (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                             corpus-epoch npos gsl)
                           acc)))))))))))

;; `PB-6`: Attach Tier-2 persistent `PackStore` to `branch-kv-cache` & hydrate signed
;; model-fenced cross-session topic-expert sediment (`HostStorageCap.`).
(def (epistemic-followup-attach-packstore!
       (fs : epistemic-followup-state)
       (bcache : hc-branch-kv-cache)
       prog
       packstore-dir-opt
       corpus-epoch: (corpus-epoch : :fixnum := 1)
       tenant-domain: (tenant-domain : :string := "kontinuum/default")) => :boolean
  (if (not (and (string? packstore-dir-opt) (fx> (string-length packstore-dir-opt) 0)))
    #f
    (let* ((dir   (:- packstore-dir-opt :string))
           (kvdir (string-append dir "/kv-slabs"))
           (mfp   (trace-jit-model-fingerprint-from-graph prog))
           (spath (string-append dir "/topic-sediment-" (number->string mfp 16) ".sexp"))
           (ps    (hc-branch-packstore-open kvdir)))
      (hc-branch-kv-cache-attach-packstore! bcache ps)
      (set! (epistemic-followup-state-packstore-dir-opt fs) dir)
      (set! (epistemic-followup-state-sediment-path-opt fs) spath)
      (topic-lifecycle-hydrate-sediment!
        prog spath tenant-domain: tenant-domain slot-id: 1
        corpus-epoch: corpus-epoch model-digest: mfp)
      #t)))

(def (epistemic-followup-save-sediment!
       (fs : epistemic-followup-state)
       prog
       (corpus-epoch : :fixnum)
       tenant-domain: (tenant-domain : :string := "kontinuum/default")) => :boolean
  (let ((spath (epistemic-followup-state-sediment-path-opt fs)))
    (if (not (and (string? spath) (fx> (string-length spath) 0)))
      #f
      (topic-lifecycle-save-sediment!
        prog (:- spath :string) (expert-fnv64-string tenant-domain) 1 corpus-epoch
        model-digest: (trace-jit-model-fingerprint-from-graph prog)))))

(def (epistemic-followup-record-turn!
       (fs : epistemic-followup-state)
       bridge-opt
       (cut-ids : :list)
       (prompt-text : :string)
       (reply-text : :string)
       (cut-epoch : :fixnum)
       (new-live-pos : :fixnum)
       (new-live-toks : :list)) => :void
  (let* ((tidx (fx+ (epistemic-followup-state-follow-up-turn-count fs) 1))
         (rec  (make-epistemic-followup-turn-record
                 tidx cut-ids (%strip-wire-role prompt-text) reply-text cut-epoch))
         (all  (append (epistemic-followup-state-episodic-turns fs) (list rec)))
         (lim  (epistemic-followup-state-max-episodic-turns fs))
         (trim (if (fx> (length all) lim) (cdr all) all)))
    (set! (epistemic-followup-state-follow-up-turn-count fs) tidx)
    (set! (epistemic-followup-state-episodic-turns fs) trim)
    (set! (epistemic-followup-state-live-dialogue-pos fs) new-live-pos)
    (set! (epistemic-followup-state-live-dialogue-tokens fs) new-live-toks)
    (when (epistemic-chat-ics-bridge? bridge-opt)
      (epistemic-chat-ics-ingest-turn!
        (:- bridge-opt epistemic-chat-ics-bridge)
        (%strip-wire-role prompt-text)
        reply-text)))
  (void))

(def (epistemic-followup-reset-live!
       (fs : epistemic-followup-state)
       (active-cut-len : :fixnum)
       (active-cut-tokens : :list)) => :void
  (set! (epistemic-followup-state-live-dialogue-pos fs) active-cut-len)
  (set! (epistemic-followup-state-live-dialogue-tokens fs) active-cut-tokens)
  (void))

;; Advance the 5-axis active-cut epoch cleanly on monotone append, OR fail-closed
;; clear `active-cut-key-opt` whenever `blast-ids` intersects `active-cut-ids`.
(def (epistemic-followup-advance-epoch-if-clean!
       (fs : epistemic-followup-state)
       (active-cut-ids : :list)
       (blast-ids : :list)
       (new-epoch : :fixnum)) => :boolean
  (let ((ak (epistemic-followup-state-active-cut-key-opt fs)))
    (cond
      ((not (ef-cut-cache-key? ak)) #f)
      ((and (pair? blast-ids) (ef-branch-intersects-blast? active-cut-ids blast-ids))
       (set! (epistemic-followup-state-active-cut-key-opt fs) #f)
       #f)
      (else
       (let ((k (:- ak ef-cut-cache-key)))
         (set! (epistemic-followup-state-active-cut-key-opt fs)
           (make-ef-cut-cache-key
             (ef-cut-cache-key-cut-key k)
             (ef-cut-cache-key-content-digest k)
             new-epoch
             (ef-cut-cache-key-tenant-tag k)
             (ef-cut-cache-key-cert-digest k)))
         #t)))))

;; Compute exact `O(|blast_cone|)` forward `DRed` blast radius from `supersedes-ids`.
(def (epistemic-followup-compute-dred-blast
       (idx : epistemic-org-graph-index)
       (seed-ids : :list)) => :list
  (if (null? seed-ids)
    '()
    (let ((dred-adj (epistemic-org-graph-index-dred-adj idx))
          (seen     (make-hash-table))
          (queue    '())
          (out      '()))
      (for-each
        (lambda (sid)
          (when (and (string? sid) (not (hash-key? seen sid)))
            (hash-put! seen sid #t)
            (set! queue (cons sid queue))
            (set! out (cons sid out))))
        seed-ids)
      (let lp ()
        (when (pair? queue)
          (let ((u (car queue)))
            (set! queue (cdr queue))
            (for-each
              (lambda (dep)
                (when (and (string? dep) (not (hash-key? seen dep)))
                  (hash-put! seen dep #t)
                  (set! queue (cons dep queue))
                  (set! out (cons dep out))))
              (hash-ref dred-adj u '()))
            (lp))))
      (reverse out))))

(def (epistemic-followup-sync-mounted-cut!
       (fs : epistemic-followup-state)
       (ef-key : ef-cut-cache-key)
       (idx : epistemic-org-graph-index)
       (mounted-pairs : :list)
       (max-phys-seq : :fixnum)
       (cut-len : :fixnum)
       (cut-tokens : :list)) => :void
  (set! (epistemic-followup-state-active-cut-key-opt fs) ef-key)
  (let-values (((sp _ok) (epistemic-followup-build-v2p-map idx mounted-pairs max-phys-seq)))
    (set! (epistemic-followup-state-v2p-spans fs) sp))
  (epistemic-followup-reset-live! fs cut-len cut-tokens)
  (void))

(def (epistemic-followup-build-admitted-node-and-edges
       (new-section-id : :string)
       parent-id
       (supersedes-ids : :list)
       (supports-ids : :list)
       (authority : :fixnum)
       (tenant : ics-tenant-scope)
       (raw-bytes : :fixnum))
  (values
    (make-epistemic-org-node
      new-section-id parent-id (or parent-id new-section-id) 2 1
      (string-append "Admitted Causal Experience " new-section-id)
      '("causal" "admitted") '() '() '() '() #t
      +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10
      authority (ics-tenant-scope-domain-id tenant)
      raw-bytes raw-bytes raw-bytes '())
    (append
      (if (string? parent-id)
        (list (make-epistemic-lateral-edge
                parent-id new-section-id 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
        '())
      (map (lambda (sid)
             (make-epistemic-lateral-edge
               new-section-id sid 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
           supersedes-ids)
      (map (lambda (sid)
             (make-epistemic-lateral-edge
               new-section-id sid 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
           supports-ids))))

(def (epistemic-followup-record-branch-invalidation!
       (fs : epistemic-followup-state)
       (evicted : :fixnum)
       (preserved : :fixnum)) => :void
  (set! (epistemic-followup-state-selective-branch-evictions fs)
    (fx+ (epistemic-followup-state-selective-branch-evictions fs) evicted))
  (set! (epistemic-followup-state-selective-branch-preserves fs)
    (fx+ (epistemic-followup-state-selective-branch-preserves fs) preserved))
  (void))

(def (epistemic-followup-stats (fs : epistemic-followup-state)) => :list
  (using (s fs :- epistemic-followup-state)
    `((live-dialogue-pos          . ,s.live-dialogue-pos)
      (follow-up-turns            . ,s.follow-up-turn-count)
      (episodic-memory-entries    . ,(length s.episodic-turns))
      (v2p-mapped-sections        . ,(length s.v2p-spans))
      (swa-ceiling                . ,s.swa-ceiling)
      (live-append-hits           . ,s.live-append-hits)
      (ceiling-rollbacks          . ,s.ceiling-rollbacks)
      (cross-cut-memory-injects   . ,s.cross-cut-memory-injects)
      (cross-cut-memory-skips     . ,s.cross-cut-memory-skips)
      (pdrv-cert-syncs            . ,s.pdrv-cert-syncs)
      (quiescent-promotes         . ,s.quiescent-promotes)
      (selective-branch-preserves . ,s.selective-branch-preserves)
      (selective-branch-evictions . ,s.selective-branch-evictions)
      (recurrent-coalesce-waves   . ,s.recurrent-coalesce-waves)
      (l1-base-hits               . ,s.l1-base-hits)
      (l1-base-persists           . ,s.l1-base-persists))))

(.def EpistemicCausalCutFollowUpManager.
  feature-name:                'epistemic-causal-cut-1000m-followup-manager
  implementation-name:         'v2p-bijection-5axis-cut-live-append-and-selective-dred
  create:                      epistemic-followup-state-create
  make-5axis-key:              epistemic-followup-make-5axis-key
  build-v2p-map:               epistemic-followup-build-v2p-map
  encode-live-append-delta!:   epistemic-followup-encode-live-append-delta!
  augment-cross-cut-prompt:    epistemic-followup-augment-cross-cut-prompt
  collect-cut-text:            epistemic-followup-collect-cut-text
  sync-pdrv-certificate!:      epistemic-followup-sync-pdrv-certificate!
  post-turn-quiescent-promote!: epistemic-followup-post-turn-quiescent-promote!
  trace-scope-digest:          epistemic-followup-trace-scope-digest
  record-turn!:                epistemic-followup-record-turn!
  reset-live!:                 epistemic-followup-reset-live!
  compute-dred-blast:          epistemic-followup-compute-dred-blast
  stats:                       epistemic-followup-stats)
