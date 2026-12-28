;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
;;;
;;; EMMU-KV / Inference Context System (ICS) Feature-Owned POO Policy & L1
;;; `json-proto` Spec for 1000M-Scale Multi-Turn KV Cache Preservation,
;;; Append-Only Focal Delta Mounting, Multi-Branch LRU Isolation, Clean
;;; Pre-Thinking SWA Slab Spilling, Episodic Memory Association, and Stratum Anchors.
;;;
;;; Formally verified in `dev/proofs/lean/ChatIcsKvMemorySafety.lean` and
;;; `dev/proofs/quint/chat_ics_kv_memory_spec.qnt`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  +icm-default-max-delta-sections-per-turn+
  +icm-default-max-branch-roots+
  +icm-default-max-episodic-turns+
  +icm-default-max-episodic-inject+
  +icm-default-max-episodic-summary-chars+
  +icm-default-max-cold-anchor-turns+
  +icm-default-delta-ring-headroom-pct+
  +icm-default-max-single-slab-mib+
  +icm-default-max-slab-host-pool-mib+
  +icm-default-hysteresis-low-pct+
  ics-anchor-turn-index
  ics-hysteresis-low-budget
  ics-hysteresis-select-keep-watermark
  ics-kv-continue-ring-cap
  ics-delta-append-admissible?
  ics-delta-select-new-ids
  ics-delta-candidate-salient?
  ics-delta-preserve-turn0-mode
  ics-inverted-term-idf-weight
  ics-branch-cache-key-match?
  ics-branch-lru-evict-needed?
  ics-kv-clean-spill-prefix-len
  ics-episodic-memory-mode
  ics-stratum-boundary-retokenize-needed?
  ics-prompt-is-structured-org-context?
  ics-prompt-is-folded-archive?
  chat-ics-kv-memory-spec-valid?
  IcsKvMemoryContract
  EmmuKvMemoryPolicy.
  ChatIcsKvMemoryContract
  ChatIcsKvMemorySpec.
  ChatIcsKvMemoryPolicy.
  validate-chat-ics-kv-memory-spec!)

(declare (block) (standard-bindings) (extended-bindings))

(def +icm-default-max-delta-sections-per-turn+ 2)
(def +icm-default-max-branch-roots+            8)
(def +icm-default-max-episodic-turns+          8)
(def +icm-default-max-episodic-inject+         2)
(def +icm-default-max-episodic-summary-chars+  96)
(def +icm-default-max-cold-anchor-turns+       6)
(def +icm-default-delta-ring-headroom-pct+     15)
(def +icm-default-max-single-slab-mib+         384)
(def +icm-default-max-slab-host-pool-mib+      768)
(def +icm-default-hysteresis-low-pct+          60)

;; Lean-bound Anchor-Pinned Hysteresis Compaction (`EfficiencyCeilingHaltingSafety.lean`
;; Attacks 14a/14b & Theorem 23):
;;   1. Resolves Stratum-0 Anchor turn index (`1` when Turn 0 is `"system"`, else `0`)
;;      so system prompts NEVER cause Pass 2 to evict the Stratum-0 anchor!
;;   2. Quantizes turn eviction to a hysteresis low-watermark (`60%` of `budget`),
;;      eliminating consecutive-turn sliding-window `cold-prefill` thrashing!
(def (ics-anchor-turn-index (first-role : :string) (nt : :fixnum)) => :fixnum
  (if (and (fx> nt 1) (string=? first-role "system")) 1 0))

(def (ics-hysteresis-low-budget
       (budget : :fixnum)
       (low-pct : :fixnum := +icm-default-hysteresis-low-pct+)) => :fixnum
  (let ((pct (fxmax 40 (fxmin 80 low-pct))))
    (fxmax 256 (fxquotient (fx* (fxmax 256 budget) pct) 100))))

;; Returns `(values next-watermark compacted?)`:
;;   - When active tokens (`[0..anchor-idx] ∪ [base-wm..nt-1]`) fit in `budget`:
;;     keeps `base-wm` FROZEN (`compacted? = #f`) -> 100% `mode-0-prefix` KV hit!
;;   - When active tokens overflow `budget`: advances `next-wm` monotonically in one
;;     compaction jump targeting `low-budget` (`40%` free append headroom!).
(def (ics-hysteresis-select-keep-watermark
       (prev-wm : :fixnum)
       (anchor-idx : :fixnum)
       (nt : :fixnum)
       (tok-vec : :vector)
       (budget : :fixnum)
       (low-pct : :fixnum := +icm-default-hysteresis-low-pct+))
  (let* ((min-wm  (fx+ anchor-idx 1))
         (tail-lo (fxmax min-wm (fx- nt 2)))
         (base-wm (fxmax min-wm (fxmin (fxmax prev-wm min-wm) tail-lo)))
         (sum-rng (lambda (lo hi)
                    (let lp ((i lo) (s 0))
                      (if (fx>= i hi) s
                        (lp (fx+ i 1) (fx+ s (:- (vector-ref tok-vec i) :fixnum)))))))
         (anc-end (fxmin nt min-wm))
         (pin-tok (sum-rng 0 anc-end))
         (act-tok (fx+ pin-tok (sum-rng base-wm nt))))
    (if (fx<= act-tok budget)
      (values base-wm #f)
      (let* ((low-b    (ics-hysteresis-low-budget budget low-pct))
             (tail-tok (sum-rng tail-lo nt))
             (used0    (fx+ pin-tok tail-tok)))
        (let lp ((i (fx- tail-lo 1)) (used used0) (wm tail-lo))
          (if (fx< i base-wm)
            (values wm #t)
            (let ((tk (:- (vector-ref tok-vec i) :fixnum)))
              (if (fx<= (fx+ used tk) low-b)
                (lp (fx- i 1) (fx+ used tk) i)
                (values wm #t)))))))))

(def (ics-kv-continue-ring-cap
       (max-seq : :fixnum)
       (headroom-pct : :fixnum := +icm-default-delta-ring-headroom-pct+)) => :fixnum
  (let* ((ms  (fxmax 64 max-seq))
         (hp  (fxmax 5 (fxmin 30 headroom-pct)))
         (res (fxmax 64 (fxquotient (fx* ms hp) 100))))
    (fxmax 64 (fx- ms res))))

(def (ics-delta-append-admissible?
       (has-cached-base? : :boolean) (has-new-defeats? : :boolean)
       (cur-prompt-toks : :fixnum) (delta-toks : :fixnum) (max-gen : :fixnum)
       (max-seq : :fixnum) (swa-ceiling : :fixnum) (delta-sec-count : :fixnum)
       (max-delta-secs : :fixnum := +icm-default-max-delta-sections-per-turn+)
       (headroom-pct : :fixnum := +icm-default-delta-ring-headroom-pct+)) => :boolean
  (let* ((cap  (ics-kv-continue-ring-cap max-seq headroom-pct))
         (need (fx+ cur-prompt-toks (fx+ (fxmax 0 delta-toks) (fxmax 0 max-gen)))))
    (and has-cached-base?
         (not has-new-defeats?)
         (fx> cur-prompt-toks 0)
         (fx>= delta-toks 0)
         (fx>= max-gen 0)
         (fx> max-delta-secs 0)
         (fx>= delta-sec-count 0)
         (fx<= delta-sec-count max-delta-secs)
         (fx<= need cap)
         (or (fx<= swa-ceiling 0) (fx<= need swa-ceiling)))))

(def (ics-delta-select-new-ids
       (mounted-ids : :list) (candidate-ids : :list)
       (max-delta-secs : :fixnum := +icm-default-max-delta-sections-per-turn+)) => :list
  (if (or (null? candidate-ids) (fx<= max-delta-secs 0))
    '()
    (let ((seen (make-hash-table)))
      (for-each (lambda (id) (hash-put! seen id #t)) mounted-ids)
      (let lp ((xs candidate-ids) (k 0) (acc '()))
        (if (or (null? xs) (fx>= k max-delta-secs))
          (reverse acc)
          (let ((id (car xs)))
            (if (hash-key? seen id)
              (lp (cdr xs) k acc)
              (begin
                (hash-put! seen id #t)
                (lp (cdr xs) (fx+ k 1) (cons id acc))))))))))

(def (ics-delta-candidate-salient? (score : :fixnum) (top-score : :fixnum)) => :boolean
  (and (fx> score 0) (fx> top-score 0) (fx>= (fx* score 4) top-score)))

(def (ics-delta-preserve-turn0-mode
       (has-cached-base? : :boolean) (has-new-defeats? : :boolean)
       (delta-sec-count : :fixnum) (cur-prompt-toks : :fixnum) (delta-toks : :fixnum)
       (max-gen : :fixnum) (max-seq : :fixnum) (swa-ceiling : :fixnum)
       (max-delta-secs : :fixnum := +icm-default-max-delta-sections-per-turn+)
       (headroom-pct : :fixnum := +icm-default-delta-ring-headroom-pct+)) => :symbol
  (cond
    ((not (ics-delta-append-admissible?
            has-cached-base? has-new-defeats? cur-prompt-toks delta-toks max-gen
            max-seq swa-ceiling delta-sec-count max-delta-secs headroom-pct))
     'atomic-reproject-compact)
    ((fx= delta-sec-count 0) 'exact-prefix-reuse)
    (else 'append-only-delta)))

(def (ics-inverted-term-idf-weight
       (df : :fixnum) (total-sections : :fixnum) (term-len : :fixnum)
       (max-df-pct : :fixnum := 60)) => :fixnum
  (cond
    ((or (fx<= df 0) (fx<= total-sections 0) (fx< term-len 3)) 0)
    ((and (fx>= total-sections 4)
          (fx> (fx* df 100) (fx* total-sections (fxmax 1 (fxmin 100 max-df-pct)))))
     0)
    (else
     (let* ((rarity (fxmax 1 (fxquotient (fx* total-sections 10) df)))
            (len-b  (if (fx>= term-len 6) 3 1)))
       (fx* rarity len-b)))))

(def (ics-branch-cache-key-match?
       (stored-root : :string) (stored-epoch : :fixnum) (stored-tenant : :fixnum)
       (req-root : :string)    (req-epoch : :fixnum)    (req-tenant : :fixnum)) => :boolean
  (and (fx> (string-length stored-root) 0)
       (string=? stored-root req-root)
       (fx= stored-epoch req-epoch)
       (fx= stored-tenant req-tenant)))

(def (ics-branch-lru-evict-needed? (cur-count : :fixnum) (max-branches : :fixnum)) => :boolean
  (and (fx> max-branches 0) (fx>= cur-count max-branches)))

(def (ics-kv-clean-spill-prefix-len
       (has-rec? : :boolean) (live-kv-len : :fixnum) (clean-pf-len : :fixnum)
       (swa-window : :fixnum) (min-tokens : :fixnum) (live-lcp : :fixnum)
       (min-divergence : :fixnum)) => :fixnum
  (if (and (not has-rec?)
           (fx> swa-window 0)
           (fx> live-kv-len (fx+ swa-window 1))
           (fx>= clean-pf-len min-tokens)
           (fx< clean-pf-len live-kv-len)
           (fx>= (fx- clean-pf-len live-lcp) min-divergence))
    clean-pf-len
    live-kv-len))

(def (ics-episodic-memory-mode
       (turns-evicted? : :boolean) (kept-episodic-count : :fixnum)
       (anaphoric-cue? : :boolean) (novel-overlap-count : :fixnum)
       (max-inject : :fixnum := +icm-default-max-episodic-inject+))
  (if (not turns-evicted?)
    (values 'live-kv-sufficient 0)
    (let ((cap (fxmax 0 (fxmin (fxmin kept-episodic-count max-inject) 2))))
      (cond
        ((fx<= cap 0) (values 'cut-sufficient-skip 0))
        (anaphoric-cue? (values 'anaphoric-inject cap))
        ((fx> novel-overlap-count 0) (values 'novel-overlap-inject cap))
        (else (values 'cut-sufficient-skip 0))))))

(def (ics-stratum-boundary-retokenize-needed?
       (saved-toks : :fixnum) (nt : :fixnum)
       (max-cold-turns : :fixnum := +icm-default-max-cold-anchor-turns+)) => :boolean
  (and (fx<= saved-toks 0) (fx>= nt 2) (fx<= nt (fxmax 2 max-cold-turns))))

(def (%str-contains? (hay : :string) (ndl : :string)) => :boolean
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (if (or (fx<= nn 0) (fx> nn hn))
      #f
      (let ((c0 (string-ref ndl 0)) (lim (fx- hn nn)))
        (let lp ((i 0))
          (cond
            ((fx> i lim) #f)
            ((and (char=? (string-ref hay i) c0)
                  (let eq ((j 1))
                    (or (fx>= j nn)
                        (and (char=? (string-ref hay (fx+ i j)) (string-ref ndl j))
                             (eq (fx+ j 1))))))
             #t)
            (else (lp (fx+ i 1)))))))))

;; Pure structural Org-Mode / Org-Babel / EMUU envelope detector (`Theorem 130a`).
;; Zero natural-language heuristics — matches ONLY canonical Org structural syntax
;; so `idwr-natural-fork` Trigger A never hijacks Org headings or witness lists.
(def (ics-prompt-is-structured-org-context? (text : :string)) => :boolean
  (and (string? text)
       (or (%str-contains? text ":EMUU_STRATUM:")
           (%str-contains? text ":EMUU_PREFIX_LEVEL:")
           (%str-contains? text "#+BEGIN_SRC ")
           (%str-contains? text "#+begin_src ")
           (%str-contains? text "#+RESULTS:")
           (%str-contains? text "#+results:")
           (and (%str-contains? text ":PROPERTIES:")
                (%str-contains? text ":END:")))))

(def (ics-prompt-is-folded-archive? (text : :string)) => :boolean
  (and (string? text)
       (or (ics-prompt-is-structured-org-context? text)
           (%str-contains? text "[Folded L1 Range ")
           (%str-contains? text "[ICS Focal Delta]")
           (%str-contains? text "[ICS Episodic Memory]")
           (%str-contains? text "sections archived in EMUU-KV"))))

(def (chat-ics-kv-memory-spec-valid?
       (max-delta-secs : :fixnum) (max-branch-roots : :fixnum)
       (max-episodic-turns : :fixnum) (max-episodic-inject : :fixnum)
       (max-episodic-summary-chars : :fixnum) (max-cold-anchor-turns : :fixnum)
       (delta-ring-headroom-pct : :fixnum)
       (max-single-slab-mib : :fixnum := +icm-default-max-single-slab-mib+)
       (max-slab-host-pool-mib : :fixnum := +icm-default-max-slab-host-pool-mib+)) => :boolean
  (and (fx>= max-delta-secs 1) (fx<= max-delta-secs 4)
       (fx>= max-branch-roots 2) (fx<= max-branch-roots 16)
       (fx>= max-episodic-turns 2) (fx<= max-episodic-turns 16)
       (fx>= max-episodic-inject 1) (fx<= max-episodic-inject 2)
       (fx>= max-episodic-summary-chars 32) (fx<= max-episodic-summary-chars 256)
       (fx>= max-cold-anchor-turns 2) (fx<= max-cold-anchor-turns 12)
       (fx>= delta-ring-headroom-pct 5) (fx<= delta-ring-headroom-pct 30)
       (fx>= max-single-slab-mib 128) (fx<= max-single-slab-mib 512)
       (fx>= max-slab-host-pool-mib max-single-slab-mib) (fx<= max-slab-host-pool-mib 1024)))

;; ── Feature-Owned L1 `json-proto` Contract & Composable POO Policy ──────────

(def IcsKvMemoryContract
  (ProtoRecord
    (list
      (list 'policy-id                   ProtoSymbol  'chat-ics-kv-memory)
      (list 'max-delta-sections-per-turn ProtoInteger +icm-default-max-delta-sections-per-turn+)
      (list 'max-branch-roots            ProtoInteger +icm-default-max-branch-roots+)
      (list 'max-episodic-turns          ProtoInteger +icm-default-max-episodic-turns+)
      (list 'max-episodic-inject         ProtoInteger +icm-default-max-episodic-inject+)
      (list 'max-episodic-summary-chars  ProtoInteger +icm-default-max-episodic-summary-chars+)
      (list 'max-cold-anchor-turns       ProtoInteger +icm-default-max-cold-anchor-turns+)
      (list 'delta-ring-headroom-pct     ProtoInteger +icm-default-delta-ring-headroom-pct+)
      (list 'max-single-slab-mib         ProtoInteger +icm-default-max-single-slab-mib+)
      (list 'max-slab-host-pool-mib      ProtoInteger +icm-default-max-slab-host-pool-mib+))))

(def ChatIcsKvMemoryContract IcsKvMemoryContract)

(def (validate-chat-ics-kv-memory-spec! spec)
  (unless (chat-ics-kv-memory-spec-valid?
            (:- (.@ spec max-delta-sections-per-turn) :fixnum)
            (:- (.@ spec max-branch-roots) :fixnum)
            (:- (.@ spec max-episodic-turns) :fixnum)
            (:- (.@ spec max-episodic-inject) :fixnum)
            (:- (.@ spec max-episodic-summary-chars) :fixnum)
            (:- (.@ spec max-cold-anchor-turns) :fixnum)
            (:- (.@ spec delta-ring-headroom-pct) :fixnum)
            (:- (.@ spec max-single-slab-mib) :fixnum)
            (:- (.@ spec max-slab-host-pool-mib) :fixnum))
    (error "validate-ics-kv-memory-spec!: spec out of Lean 4 proven bounds"
           (.@ spec policy-id)))
  #t)

(def IcsKvMemoryDefaultJson
  (json-proto IcsKvMemoryContract "./specs/ics-kv-memory-default.json"))

(.def (EmmuKvMemoryPolicy. self [IcsKvMemoryDefaultJson])
  feature-name:                    'idwr-context-folding/ics-kv-memory-policy
  implementation-name:             'append-only-delta-lru-branch-clean-swa-spill-episodic-gate
  continue-ring-cap:               ics-kv-continue-ring-cap
  delta-append-admissible?:        ics-delta-append-admissible?
  delta-select-new-ids:            ics-delta-select-new-ids
  delta-preserve-turn0-mode:       ics-delta-preserve-turn0-mode
  inverted-term-idf-weight:        ics-inverted-term-idf-weight
  branch-cache-key-match?:         ics-branch-cache-key-match?
  branch-lru-evict-needed?:        ics-branch-lru-evict-needed?
  clean-spill-prefix-len:          ics-kv-clean-spill-prefix-len
  episodic-memory-mode:            ics-episodic-memory-mode
  stratum-retokenize-needed?:      ics-stratum-boundary-retokenize-needed?
  spec-valid?:                     chat-ics-kv-memory-spec-valid?
  .to-json:                        (lambda () (proto->json-hash IcsKvMemoryContract self))
  .extend:                         (lambda (layer) (proto-compose layer self)))

(def ChatIcsKvMemorySpec. EmmuKvMemoryPolicy.)
(def ChatIcsKvMemoryPolicy. EmmuKvMemoryPolicy.)
(force-object EmmuKvMemoryPolicy.)
(validate-chat-ics-kv-memory-spec! EmmuKvMemoryPolicy.)
