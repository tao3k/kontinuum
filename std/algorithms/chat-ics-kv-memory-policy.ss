;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/chat-ics-kv-memory-policy
;;;
;;; Pure Tier-1 Single-Source-of-Truth algebraic policy for 1000M-scale
;;; Inference Context System (ICS) multi-turn KV cache preservation, append-only
;;; focal delta mounting, multi-branch LRU conversation isolation, clean
;;; pre-thinking SWA slab boundary spilling, cut-sufficient episodic reasoning
;;; memory association, and warm incremental stratum anchor sync (`ICM-1..6`).
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/ChatIcsKvMemorySafety.lean`
;;;   - `dev/proofs/quint/chat_ics_kv_memory_spec.qnt`
;;;   - `t/yanxu/Server/chat-ics-kv-memory-pbt-test.ss`
;;;
;;; Strictly `STD_IMPORTS_HIGHER=0`: ZERO C/FFI, ZERO I/O, ZERO mutable globals.

(import (only-in :clan/poo/object .def))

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
  ics-prompt-is-folded-archive?
  ics-bkl-mode-b-max-layer-misses
  chat-ics-kv-memory-spec-valid?
  ChatIcsKvMemoryPolicy.)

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

;; Effective physical KV continuation ceiling preserving >= headroom-pct% (min 64 tok)
;; for active-turn generation so append-only delta turns never trip KV overflow.
(def (ics-kv-continue-ring-cap
       (max-seq : :fixnum)
       (headroom-pct : :fixnum := +icm-default-delta-ring-headroom-pct+)) => :fixnum
  (let* ((ms  (fxmax 64 max-seq))
         (hp  (fxmax 5 (fxmin 30 headroom-pct)))
         (res (fxmax 64 (fxquotient (fx* ms hp) 100))))
    (fxmax 64 (fx- ms res))))

;; `ICM-1`: Append-only ICS delta mounting admissibility gate.
;; Preserves Turn 0..k-1 100% immutable in GPU KV when `delta-sec-count` new sections
;; fit cleanly inside the physical continuation ring (and SWA ring if `swa-ceiling > 0`).
(def (ics-delta-append-admissible?
       (has-cached-base? : :boolean)
       (has-new-defeats? : :boolean)
       (cur-prompt-toks : :fixnum)
       (delta-toks : :fixnum)
       (max-gen : :fixnum)
       (max-seq : :fixnum)
       (swa-ceiling : :fixnum)
       (delta-sec-count : :fixnum)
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

;; `ICM-2`: Strictly deduplicated, monotone delta section selector (`[RED-NEG-ICM-2]`).
;; Returns at most `max-delta-secs` IDs from `candidate-ids` absent from `mounted-ids`.
(def (ics-delta-select-new-ids
       (mounted-ids : :list)
       (candidate-ids : :list)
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

;; `ICM-2b`: Relative salience floor rejecting weak incidental 1-word noise matches
;; (`score * 4 < top-score`) from triggering unnecessary append-only delta mounts.
(def (ics-delta-candidate-salient? (score : :fixnum) (top-score : :fixnum)) => :boolean
  (and (fx> score 0)
       (fx> top-score 0)
       (fx>= (fx* score 4) top-score)))

;; `ICM-1/5`: Select Turn-0 preservation mode:
;;   - `'exact-prefix-reuse`: 0 new delta sections needed & within ring -> 100% KV LCP!
;;   - `'append-only-delta`: new focal section(s) mounted on Turn k -> Turn 0..k-1 immutable!
;;   - `'atomic-reproject-compact`: cold Turn 1, defeat, or KV ring ceiling -> clean re-projection.
(def (ics-delta-preserve-turn0-mode
       (has-cached-base? : :boolean)
       (has-new-defeats? : :boolean)
       (delta-sec-count : :fixnum)
       (cur-prompt-toks : :fixnum)
       (delta-toks : :fixnum)
       (max-gen : :fixnum)
       (max-seq : :fixnum)
       (swa-ceiling : :fixnum)
       (max-delta-secs : :fixnum := +icm-default-max-delta-sections-per-turn+)
       (headroom-pct : :fixnum := +icm-default-delta-ring-headroom-pct+)) => :symbol
  (cond
    ((not (ics-delta-append-admissible?
            has-cached-base? has-new-defeats? cur-prompt-toks delta-toks max-gen
            max-seq swa-ceiling delta-sec-count max-delta-secs headroom-pct))
     'atomic-reproject-compact)
    ((fx= delta-sec-count 0)
     'exact-prefix-reuse)
    (else
     'append-only-delta)))

;; `ICM-2`: Pure IDF weight for inverted term-postings retrieval.
;; Rejects ubiquitous boilerplate (`df * 100 > total-sections * max-df-pct` when `total-sections >= 4`).
(def (ics-inverted-term-idf-weight
       (df : :fixnum)
       (total-sections : :fixnum)
       (term-len : :fixnum)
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

;; `ICM-3`: Strict 3-axis multi-branch conversation root isolation (`[RED-NEG-ICM-6]`).
(def (ics-branch-cache-key-match?
       (stored-root : :string) (stored-epoch : :fixnum) (stored-tenant : :fixnum)
       (req-root : :string)    (req-epoch : :fixnum)    (req-tenant : :fixnum)) => :boolean
  (and (fx> (string-length stored-root) 0)
       (string=? stored-root req-root)
       (fx= stored-epoch req-epoch)
       (fx= stored-tenant req-tenant)))

;; `ICM-3`: Bounded LRU conversation branch eviction predicate.
(def (ics-branch-lru-evict-needed? (cur-count : :fixnum) (max-branches : :fixnum)) => :boolean
  (and (fx> max-branches 0) (fx>= cur-count max-branches)))

;; `ICM-3b`: Clean pre-thinking SWA-safe slab spill boundary selector (`[RED-NEG-ICM-3]`).
;; On non-recurrent GQA+SWA models (`has-rec? = #f, swa-window > 0`), any slab captured
;; beyond `swa-window + 1` is non-rewindable (`lcp == slab-len` required on restore).
;; Spilling the clean pre-decode prefix `clean-pf-len` (intact in unwrapped live GPU KV)
;; eliminates ephemeral thinking-trace mismatch and guarantees 100% exact 1-CB restore!
(def (ics-kv-clean-spill-prefix-len
       (has-rec? : :boolean)
       (live-kv-len : :fixnum)
       (clean-pf-len : :fixnum)
       (swa-window : :fixnum)
       (min-tokens : :fixnum)
       (live-lcp : :fixnum)
       (min-divergence : :fixnum)) => :fixnum
  (if (and (not has-rec?)
           (fx> swa-window 0)
           (fx> live-kv-len (fx+ swa-window 1))
           (fx>= clean-pf-len min-tokens)
           (fx< clean-pf-len live-kv-len)
           (fx>= (fx- clean-pf-len live-lcp) min-divergence))
    clean-pf-len
    live-kv-len))

;; `ICM-4`: Cut-sufficient episodic reasoning memory association gate (`EF-9`, `[RED-NEG-ICM-4]`).
;; Returns `(values mode inject-count)`:
;;   - `('live-kv-sufficient 0)` when no prior turns were evicted (zero prompt bloat!).
;;   - `('anaphoric-inject k)` / `('novel-overlap-inject k)` (`1 <= k <= min(kept, max-inject, 2)`)
;;     when earlier turns were evicted and the active query references prior reasoning.
;;   - `('cut-sufficient-skip 0)` otherwise.
(def (ics-episodic-memory-mode
       (turns-evicted? : :boolean)
       (kept-episodic-count : :fixnum)
       (anaphoric-cue? : :boolean)
       (novel-overlap-count : :fixnum)
       (max-inject : :fixnum := +icm-default-max-episodic-inject+))
  (if (not turns-evicted?)
    (values 'live-kv-sufficient 0)
    (let ((cap (fxmax 0 (fxmin (fxmin kept-episodic-count max-inject) 2))))
      (cond
        ((fx<= cap 0) (values 'cut-sufficient-skip 0))
        (anaphoric-cue? (values 'anaphoric-inject cap))
        ((fx> novel-overlap-count 0) (values 'novel-overlap-inject cap))
        (else (values 'cut-sufficient-skip 0))))))

;; `ICM-5`: Warm continuation incremental stratum anchor sync gate.
;; When `saved-toks > 0`, prior turn boundaries are already inherited in `slot-spine-slab-ledger`
;; plus `saved-toks`, so skipping `O(nt^2)` CPU re-tokenization preserves all boundaries at 0 ms!
(def (ics-stratum-boundary-retokenize-needed?
       (saved-toks : :fixnum)
       (nt : :fixnum)
       (max-cold-turns : :fixnum := +icm-default-max-cold-anchor-turns+)) => :boolean
  (and (fx<= saved-toks 0)
       (fx>= nt 2)
       (fx<= nt (fxmax 2 max-cold-turns))))

;; `ICM-7a`: Guard preventing multi-lane `NaturalFork` Trigger-A from hijacking
;; ICS-folded archive prompts (whose Org `* Section` / `[Folded L1 Range` headers
;; are factual document structure, not multi-section essay outlines).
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

(def (ics-prompt-is-folded-archive? (text : :string)) => :boolean
  (and (string? text)
       (or (%str-contains? text "[Folded L1 Range ")
           (%str-contains? text "[ICS Focal Delta]")
           (%str-contains? text "[ICS Episodic Memory]")
           (%str-contains? text "sections archived in EMUU-KV"))))

;; `ICM-7d`: BoundedKl Mode-B per-token isolated layer-miss bailout ceiling.
;; Under tight UMA residency (`40-59%`) with `BoundedKl` (`floor <= 39322`),
;; allowing up to `min(8, max(5, n-layers / 5))` isolated `save-x[miss-li]`
;; resumes avoids premature bailout at Layer ~18 into 12 serial exact layers.
(def (ics-bkl-mode-b-max-layer-misses
       (n-layers : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (default-max-mm : :fixnum)) => :fixnum
  (if (and (fx> n-layers 0) (fx> n-experts 0)
           (fx<= floor-q16 39322)
           (fx>= (fx* cap-per-layer 100) (fx* n-experts 40)))
    (fxmax default-max-mm (fxmin 8 (fxmax 5 (fxquotient n-layers 5))))
    default-max-mm))

;; `ICM-6`: L1 JSON-Prototype spec validator matching Lean 4 proven bounds.
(def (chat-ics-kv-memory-spec-valid?
       (max-delta-secs : :fixnum)
       (max-branch-roots : :fixnum)
       (max-episodic-turns : :fixnum)
       (max-episodic-inject : :fixnum)
       (max-episodic-summary-chars : :fixnum)
       (max-cold-anchor-turns : :fixnum)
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

(.def ChatIcsKvMemoryPolicy.
  feature-name:                    'chat-ics-kv-memory-policy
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
  spec-valid?:                     chat-ics-kv-memory-spec-valid?)
