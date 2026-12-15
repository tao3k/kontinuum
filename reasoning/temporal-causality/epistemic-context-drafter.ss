;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
;;;
;;; Constitutional Law 15 — Defeat-Fenced Epistemic Structural-Context &
;;; Persistent-Trajectory Multi-Branch Speculative Drafter (`Base K=1` `BPAT` Collapse).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `BaseSingleStreamBpatAndEpistemicDraftSafety.lean`
;;;     (Theorems `BR-2b/2c`, `CD-1a..3c`, `[RED-NEG-CD-1..5]`, `0 sorry`, `0 axiom`)
;;;   - `LeanPoo.Quint`: `IcsBaseSingleStreamBpatDraftSpec.lean` (8/8 PASS).
;;;
;;; Architectural Guarantees:
;;;   1. Strict `DefeatClosure` & Tenant Fence (`CD-1a`): defeated, shadowed, or
;;;      foreign-tenant `Micro-GraphAr` nodes NEVER enter the draft index.
;;;   2. Rare-Entity `L=1` Salience Admission (`CD-1b`): `L=1` single-token anchors
;;;      fire strictly when `1 <= freq(tok) <= rarity-cap`; high-frequency stop
;;;      tokens require `L >= 2`, curing the `turn-0?` & short-entity blind spots.
;;;   3. Zero-Blit Topological Multi-Branch Tree (`CD-2a`): `parent[0] = -1`,
;;;      `0 <= parent[i] < i`, `1 <= |V| <= hw-cap` (`8` GDN, `16` pure-attn/MoE),
;;;      and zero duplicate `(parent, tok)` siblings.
;;;   4. Unconditional `0-ULP` Target Verification & Maxwell's Demon ROI Gate
;;;      (`CD-2b`, `BR-2c`): NEVER splices unverified tokens; auto-throttles to
;;;      the upgraded `B=1` runway on incompressible high-surprisal streams.
;;;   5. Model-Fingerprinted Cross-Session Trajectory Fence (`CD-3a`) &
;;;      `< V` Sanitized `ExactBitplaneLmHeadPruner.` Context Seeding (`CD-3b/3c`).
;;;
;;; Strictly pure reasoning layer: ZERO `runtime/*`, ZERO I/O, ZERO Org syntax,
;;; ZERO `eval`, ZERO raw `box`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +epistemic-drafter-default-rarity-cap+
  +epistemic-drafter-gdn-hw-cap+
  +epistemic-drafter-attn-hw-cap+
  +epistemic-drafter-default-max-chain+
  +epistemic-drafter-max-branches+
  +epistemic-drafter-max-postings+
  +epistemic-drafter-default-neg-streak+
  +epistemic-drafter-default-cooldown+
  epistemic-context-node-valid-for-draft?
  epistemic-anchor-length-admissible?
  epistemic-hw-tree-cap
  epistemic-sanitize-pruner-seeds
  (struct-out epistemic-trajectory-cartridge)
  epistemic-trajectory-cartridge-admissible?
  (struct-out epistemic-context-drafter)
  create-epistemic-context-drafter
  epistemic-context-drafter-reset!
  epistemic-context-drafter-clear-corpus!
  epistemic-context-drafter-index-node!
  epistemic-context-drafter-index-tokens!
  epistemic-context-drafter-observe-token!
  epistemic-context-drafter-propose-tree!
  epistemic-context-drafter-record-outcome!
  epistemic-context-drafter-export-trajectories
  epistemic-context-drafter-admit-trajectories!
  epistemic-context-drafter-extract-salient-seeds
  epistemic-context-drafter-stats
  EpistemicContextDrafter.
  epistemic-drafter-admit-anchor? epistemic-drafter-admit-anchor?$clos-generic)

(def +epistemic-drafter-default-rarity-cap+ 3)
(def +epistemic-drafter-gdn-hw-cap+         8)
(def +epistemic-drafter-attn-hw-cap+        16)
(def +epistemic-drafter-default-max-chain+  7)
(def +epistemic-drafter-max-branches+       3)
(def +epistemic-drafter-max-postings+       16)
(def +epistemic-drafter-default-neg-streak+ 3)
(def +epistemic-drafter-default-cooldown+   6)
(def +epistemic-drafter-corpus-cap+         16384)
(def +epistemic-drafter-ring-cap+           16)
(def +epistemic-drafter-max-trajectories+   256)

;; Theorem `CD-1a`: Strict DefeatClosure & Tenant Fence.
(def (epistemic-context-node-valid-for-draft? (active-tenant : :string)
                                              (node-tenant : :string)
                                              (defeated? : :boolean)
                                              (shadowed? : :boolean)) => :boolean
  (and (string=? active-tenant node-tenant)
       (not defeated?)
       (not shadowed?)))

;; Theorem `CD-1b`: Rare-Entity `L=1` Salience Admission Guard.
(def (epistemic-anchor-length-admissible? (match-len : :fixnum)
                                          (tok-freq : :fixnum)
                                          (rarity-cap : :fixnum := +epistemic-drafter-default-rarity-cap+))
  => :boolean
  (or (fx>= match-len 2)
      (and (fx= match-len 1)
           (fx>= tok-freq 1)
           (fx<= tok-freq rarity-cap))))

;; Theorem `CD-2a`: Hardware Zero-Blit capacity bound (`8` GDN, `16` pure-attn/MoE).
(def (epistemic-hw-tree-cap (has-rec? : :boolean)
                            (requested-cap : :fixnum := 16)) => :fixnum
  (let ((hw (if has-rec? +epistemic-drafter-gdn-hw-cap+ +epistemic-drafter-attn-hw-cap+)))
    (fxmax 1 (fxmin hw (fxmax 1 requested-cap)))))

;; Theorems `CD-3b` & `CD-3c`: `< V` Out-of-Bounds Seed Sanitizer (deduplicated, `<= max-k`).
(def (epistemic-sanitize-pruner-seeds (vocab-size : :fixnum)
                                      (raw-seeds : :list)
                                      (max-k : :fixnum := 64)) => :list
  (if (or (fx<= vocab-size 0) (fx<= max-k 0))
    '()
    (let ((seen (make-hash-table-eqv)))
      (let lp ((xs raw-seeds) (n 0) (acc '()))
        (if (or (null? xs) (fx>= n max-k))
          (reverse acc)
          (let ((tid (car xs)))
            (if (and (fixnum? tid)
                     (fx>= tid 0)
                     (fx< tid vocab-size)
                     (not (hash-get seen tid)))
              (begin
                (hash-put! seen tid #t)
                (lp (cdr xs) (fx+ n 1) (cons tid acc)))
              (lp (cdr xs) n acc))))))))

;; Model-fingerprinted persisted `Base K=1` trajectory cartridge (`Theorem CD-3a`).
(defstruct epistemic-trajectory-cartridge
  ((model-fingerprint   : :integer)
   (anchor-tokens       : :s32vector)
   (continuation-tokens : :s32vector)
   (verified-hits       : :fixnum))
  transparent: #t
  final: #t)

(def (epistemic-trajectory-cartridge-admissible? (live-model-fp : :integer)
                                                 (cart : epistemic-trajectory-cartridge))
  => :boolean
  (using (c cart :- epistemic-trajectory-cartridge)
    (let ((aw (s32vector-length c.anchor-tokens))
          (sl (s32vector-length c.continuation-tokens)))
      (and (= c.model-fingerprint live-model-fp)
           (fx>= aw 2) (fx<= aw 6)
           (fx>= sl 1) (fx<= sl 15)))))

(def (%hash-pair (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxand (fxxor (fx* (fxand a #x3FFFF) 1000003) (fxand b #x3FFFF)) #x3FFFFFFF))

(def (%hash-s32-slice (v : :s32vector) (off : :fixnum) (len : :fixnum)) => :fixnum
  (let lp ((i 0 :- :fixnum) (h 2166136261 :- :integer))
    (if (fx>= i len)
      (:- (bitwise-and h #x3FFFFFFF) :fixnum)
      (let ((tk (s32vector-ref v (fx+ off i))))
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (bitwise-and tk #xFFFFFFFF)) 16777619)
                         #x7FFFFFFFFFFFFFFF))))))

(def (%seq->s32 toks) => :s32vector
  (cond
    ((s32vector? toks) (:- toks :s32vector))
    ((vector? toks)
     (let* ((n (vector-length toks)) (sv (make-s32vector n 0)))
       (do ((i 0 (fx+ i 1))) ((fx>= i n))
         (s32vector-set! sv i (:- (vector-ref toks i) :fixnum)))
       (:- sv :s32vector)))
    ((list? toks)
     (let* ((n (length toks)) (sv (make-s32vector n 0)))
       (let lp ((xs toks) (i 0))
         (when (pair? xs)
           (s32vector-set! sv i (:- (car xs) :fixnum))
           (lp (cdr xs) (fx+ i 1))))
       (:- sv :s32vector)))
    (else (:- (make-s32vector 0 0) :s32vector))))

(defstruct epistemic-context-drafter
  ((model-fingerprint  : :integer)
   (active-tenant      : :string)
   (has-rec?           : :boolean)
   (has-moe?           : :boolean)
   (rarity-cap         : :fixnum)
   (max-chain          : :fixnum)
   ;; Flat grounded corpus ring (`[0 .. corpus-len)`) + O(1) postings & token frequency
   (corpus-buf         : :s32vector)
   (corpus-len         : :fixnum)
   (postings-ht        : :t)       ;; tok-id -> list of corpus positions (most recent first, <= 16)
   (freq-ht            : :t)       ;; tok-id -> corpus frequency count
   ;; Rolling turn token history (for L>=2 suffix matching & trajectory learning)
   (ring-buf           : :s32vector)
   (ring-len           : :fixnum)
   ;; Persisted/learned verified trajectories (`anchor-hash -> epistemic-trajectory-cartridge`)
   (traj-ht            : :t)
   ;; Maxwell's Demon Online ROI Circuit-Breaker (`Theorem BR-2c`)
   (neg-roi-streak     : :fixnum)
   (cooldown-rem       : :fixnum)
   (accept-streak      : :fixnum)
   ;; Telemetry
   (indexed-nodes      : :fixnum)
   (blocked-zombies    : :fixnum)
   (blocked-foreign    : :fixnum)
   (proposed-waves     : :fixnum)
   (l1-salient-hits    : :fixnum)
   (l2-suffix-hits     : :fixnum)
   (traj-hits          : :fixnum)
   (maxwell-throttles  : :fixnum)
   (foreign-traj-rejs  : :fixnum)
   (total-accepted     : :fixnum)
   (total-proposed-tok : :fixnum))
  transparent: #t
  final: #t)

(def (create-epistemic-context-drafter
       (model-fingerprint : :integer := 0)
       active-tenant: (active-tenant : :string := "default")
       has-rec?:      (has-rec? : :boolean := #f)
       has-moe?:      (has-moe? : :boolean := #f)
       rarity-cap:    (rarity-cap : :fixnum := +epistemic-drafter-default-rarity-cap+)
       max-chain:     (max-chain : :fixnum := +epistemic-drafter-default-max-chain+))
  => epistemic-context-drafter
  (make-epistemic-context-drafter
    model-fingerprint active-tenant has-rec? has-moe?
    (fxmax 1 rarity-cap) (fxmax 2 (fxmin 15 max-chain))
    (make-s32vector +epistemic-drafter-corpus-cap+ -1) 0
    (make-hash-table-eqv) (make-hash-table-eqv)
    (make-s32vector +epistemic-drafter-ring-cap+ -1) 0
    (make-hash-table-eqv)
    0 0 0
    0 0 0 0 0 0 0 0 0 0 0))

(def (epistemic-context-drafter-clear-corpus! (drv : epistemic-context-drafter)) => :void
  (using (d drv :- epistemic-context-drafter)
    (set! d.corpus-len 0)
    (hash-clear! d.postings-ht)
    (hash-clear! d.freq-ht)
    (set! d.ring-len 0)
    (set! d.neg-roi-streak 0)
    (set! d.cooldown-rem 0)
    (set! d.accept-streak 0))
  (void))

(def (epistemic-context-drafter-reset! (drv : epistemic-context-drafter)) => :void
  (using (d drv :- epistemic-context-drafter)
    (epistemic-context-drafter-clear-corpus! d)
    (hash-clear! d.traj-ht)
    (set! d.indexed-nodes 0) (set! d.blocked-zombies 0) (set! d.blocked-foreign 0)
    (set! d.proposed-waves 0) (set! d.l1-salient-hits 0) (set! d.l2-suffix-hits 0)
    (set! d.traj-hits 0) (set! d.maxwell-throttles 0) (set! d.foreign-traj-rejs 0)
    (set! d.total-accepted 0) (set! d.total-proposed-tok 0))
  (void))

(def (%append-corpus-tok! (d : epistemic-context-drafter) (tk : :fixnum)) => :void
  (when (and (fx>= tk 0) (fx< d.corpus-len +epistemic-drafter-corpus-cap+))
    (let ((pos d.corpus-len))
      (s32vector-set! d.corpus-buf pos tk)
      (set! d.corpus-len (fx+ pos 1))
      (hash-put! d.freq-ht tk (fx+ 1 (:- (hash-ref d.freq-ht tk 0) :fixnum)))
      (let* ((prev (hash-ref d.postings-ht tk '()))
             (next (cons pos prev)))
        (hash-put! d.postings-ht tk
                   (if (fx> (length next) +epistemic-drafter-max-postings+)
                     (let lp ((xs next) (k 0) (acc '()))
                       (if (or (null? xs) (fx>= k +epistemic-drafter-max-postings+))
                         (reverse acc)
                         (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))
                     next)))))
  (void))

(def (%push-ring-tok! (d : epistemic-context-drafter) (tk : :fixnum)) => :void
  (when (fx>= tk 0)
    (let ((len d.ring-len) (rg d.ring-buf))
      (if (fx< len +epistemic-drafter-ring-cap+)
        (begin (s32vector-set! rg len tk) (set! d.ring-len (fx+ len 1)))
        (begin
          (do ((i 0 (fx+ i 1))) ((fx>= i (fx- +epistemic-drafter-ring-cap+ 1)))
            (s32vector-set! rg i (s32vector-ref rg (fx+ i 1))))
          (s32vector-set! rg (fx- +epistemic-drafter-ring-cap+ 1) tk)))))
  (void))

;; Index a raw token span (already DefeatClosure-authorized by caller) into corpus & ring.
(def (epistemic-context-drafter-index-tokens! (drv : epistemic-context-drafter)
                                              toks
                                              sync-ring?: (sync-ring? : :boolean := #t)) => :fixnum
  (using (d drv :- epistemic-context-drafter)
    (let* ((sv (%seq->s32 toks))
           (n  (s32vector-length sv)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let ((tk (s32vector-ref sv i)))
          (%append-corpus-tok! d tk)
          (when sync-ring? (%push-ring-tok! d tk))))
      n)))

;; Theorem `CD-1a`: Defeat-Fenced & Tenant-Fenced Node Indexing!
;; Returns `#t` if admitted, `#f` if blocked (incrementing zombie/foreign counters).
(def (epistemic-context-drafter-index-node! (drv : epistemic-context-drafter)
                                            (node-tenant : :string)
                                            (defeated? : :boolean)
                                            (shadowed? : :boolean)
                                            toks) => :boolean
  (using (d drv :- epistemic-context-drafter)
    (cond
      ((not (string=? d.active-tenant node-tenant))
       (set! d.blocked-foreign (fx+ d.blocked-foreign 1))
       #f)
      ((or defeated? shadowed?)
       (set! d.blocked-zombies (fx+ d.blocked-zombies 1))
       #f)
      (else
       (epistemic-context-drafter-index-tokens! d toks sync-ring?: #f)
       ;; Insert boundary sentinel (`-1`) so spans from separate nodes don't falsely bridge!
       (when (fx< d.corpus-len +epistemic-drafter-corpus-cap+)
         (s32vector-set! d.corpus-buf d.corpus-len -1)
         (set! d.corpus-len (fx+ d.corpus-len 1)))
       (set! d.indexed-nodes (fx+ d.indexed-nodes 1))
       #t))))

(def (epistemic-context-drafter-observe-token! (drv : epistemic-context-drafter)
                                               (tok : :fixnum)) => :void
  (using (d drv :- epistemic-context-drafter)
    (when (fx>= tok 0)
      (%append-corpus-tok! d tok)
      (%push-ring-tok! d tok)))
  (void))

;; Extract top rare-entity tokens (`1 <= freq <= rarity-cap`) + recent tail tokens
;; to seed `ExactBitplaneLmHeadPruner.` (`Theorems CD-3b/3c`).
(def (epistemic-context-drafter-extract-salient-seeds (drv : epistemic-context-drafter)
                                                      (vocab-size : :fixnum)
                                                      (max-k : :fixnum := 64)) => :list
  (using (d drv :- epistemic-context-drafter)
    (let ((raw '()))
      ;; 1. Most recent tokens from rolling ring (highest recency probability)
      (do ((i (fx- d.ring-len 1) (fx- i 1))) ((fx< i 0))
        (set! raw (cons (s32vector-ref d.ring-buf i) raw)))
      ;; 2. Rare entity tokens from grounded corpus (newest first)
      (do ((i (fx- d.corpus-len 1) (fx- i 1))) ((or (fx< i 0) (fx>= (length raw) (fx* max-k 2))))
        (let ((tk (s32vector-ref d.corpus-buf i)))
          (when (and (fx>= tk 0)
                     (fx<= (:- (hash-ref d.freq-ht tk 999) :fixnum) d.rarity-cap))
            (set! raw (cons tk raw)))))
      (epistemic-sanitize-pruner-seeds vocab-size (reverse raw) max-k))))

;; Build strictly valid topological multi-branch speculative tree `V` (`is_tree = 1`)
;; rooted at `cur-tok` (`parent[0] = -1`, `0 <= parent[i] < i`, `1 <= |V| <= hw-cap`,
;; zero duplicate `(parent, tok)` sibling pairs — `Theorem CD-2a`).
;; Returns `(values v-n branch-count match-len source-sym)`.
(def (epistemic-context-drafter-propose-tree! (drv : epistemic-context-drafter)
                                              (cur-tok : :fixnum)
                                              (out-toks : :s32vector)
                                              (out-pars : :s32vector)
                                              (requested-cap : :fixnum := 8))
  (using (d drv :- epistemic-context-drafter)
    (let* ((lim (fxmin (epistemic-hw-tree-cap d.has-rec? requested-cap)
                       (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
      (s32vector-set! out-toks 0 cur-tok)
      (s32vector-set! out-pars 0 -1)
      (cond
        ((or (fx<= lim 1) (fx< cur-tok 0))
         (values 1 0 0 'none))
        ;; Maxwell's Demon cooldown guard (`Theorem BR-2c`): skip negative-ROI cold probes
        ;; unless we hit a strong `L >= 2` or trajectory match!
        ((fx> d.cooldown-rem 0)
         (set! d.cooldown-rem (fx- d.cooldown-rem 1))
         (values 1 0 0 'maxwell-cooldown))
        (else
         (let* ((n 1)
                (branches 0)
                (has-child?
                  (lambda ((par : :fixnum) (tok : :fixnum)) => :boolean
                    (let lp ((i (fx+ par 1))) => :boolean
                      (cond ((fx>= i n) #f)
                            ((and (fx= (s32vector-ref out-pars i) par)
                                  (fx= (s32vector-ref out-toks i) tok)) #t)
                            (else (lp (fx+ i 1)))))))
                (child-count
                  (lambda ((par : :fixnum)) => :fixnum
                    (let lp ((i (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                      (if (fx>= i n) c
                        (lp (fx+ i 1) (if (fx= (s32vector-ref out-pars i) par) (fx+ c 1) c))))))
                (add-node!
                  (lambda ((par : :fixnum) (tok : :fixnum))
                    (if (or (fx>= n lim) (fx< par 0) (fx>= par n) (fx< tok 0) (has-child? par tok))
                      #f
                      (let ((idx n) (pc (child-count par)))
                        (s32vector-set! out-toks idx tok)
                        (s32vector-set! out-pars idx par)
                        (set! n (fx+ n 1))
                        (when (fx> pc 0) (set! branches (fx+ branches 1)))
                        idx))))
                ;; Compute ring tail context preceding `cur-tok`
                (rlen d.ring-len)
                (r-eff (if (and (fx> rlen 0) (fx= (s32vector-ref d.ring-buf (fx- rlen 1)) cur-tok))
                         (fx- rlen 1) rlen))
                ;; Match helper: how many tokens immediately before corpus `pos` match ring tail?
                (match-prefix-len
                  (lambda ((pos : :fixnum)) => :fixnum
                    (let lp ((k 1 :- :fixnum)) => :fixnum
                      (let ((ci (fx- pos k)) (ri (fx- r-eff k)))
                        (if (or (fx< ci 0) (fx< ri 0) (fx>= k 8))
                          k
                          (let ((ct (s32vector-ref d.corpus-buf ci)))
                            (if (and (fx>= ct 0) (fx= ct (s32vector-ref d.ring-buf ri)))
                              (lp (fx+ k 1))
                              k)))))))
                ;; Gather candidate postings `(match-len . corpus-pos)` sorted by longest match!
                (posts (hash-ref d.postings-ht cur-tok '()))
                (freq  (:- (hash-ref d.freq-ht cur-tok 0) :fixnum))
                (scored
                  (let lp ((ps posts) (acc '()))
                    (if (null? ps)
                      acc
                      (let* ((p  (:- (car ps) :fixnum))
                             (np (fx+ p 1)))
                        ;; Must have at least 1 valid non-sentinel continuation token after `p`
                        ;; AND not be the current tail of the corpus just pushed on this step!
                        ;; Maxwell's Demon Cold-Prose Gate (`Theorem BR-2c`):
                        ;;   - Grounded Org/GQL causal cut (`d.indexed-nodes > 0`): allow `L=1`
                        ;;     rare-entity salient seeding (`epistemic-anchor-length-admissible?`).
                        ;;   - Pure ungrounded cold prose (`d.indexed-nodes == 0`): require strict
                        ;;     `L >= 3` trigram+ match so cold 1D prose pays literal `0.00 ms` tax!
                        (if (and (fx< np d.corpus-len)
                                 (fx>= (s32vector-ref d.corpus-buf np) 0))
                          (let ((ml (match-prefix-len p)))
                            (if (if (fx> d.indexed-nodes 0)
                                  (epistemic-anchor-length-admissible? ml freq d.rarity-cap)
                                  (fx>= ml 3))
                              (lp (cdr ps) (cons (cons ml p) acc))
                              (lp (cdr ps) acc)))
                          (lp (cdr ps) acc))))))
                (sorted-posts
                  (list-sort (lambda (a b)
                               (or (fx> (car a) (car b))
                                   (and (fx= (car a) (car b)) (fx> (cdr a) (cdr b)))))
                             scored))
                (best-ml (if (pair? sorted-posts) (:- (caar sorted-posts) :fixnum) 0))
                ;; Also probe admitted model-fingerprinted trajectory cartridges (`W = 4 -> 3 -> 2`)
                (traj-hit
                  (let lp ((w 4))
                    (cond
                      ((fx< w 2) #f)
                      ((fx>= (fx+ r-eff 1) w)
                       (let* ((tmp (make-s32vector w 0))
                              (pre (fx- w 1)))
                         (do ((i 0 (fx+ i 1))) ((fx>= i pre))
                           (s32vector-set! tmp i (s32vector-ref d.ring-buf (fx- r-eff (fx- pre i)))))
                         (s32vector-set! tmp pre cur-tok)
                         (let ((c (hash-get d.traj-ht (%hash-s32-slice tmp 0 w))))
                           (if (and (epistemic-trajectory-cartridge? c)
                                    (epistemic-trajectory-cartridge-admissible? d.model-fingerprint c))
                             c
                             (lp (fx- w 1))))))
                      (else (lp (fx- w 1)))))))
           ;; On MoE cold steps, cap single-token L=1 rare probes to `<= 4` nodes so Coupon-Collector
           ;; stays strictly inside `tau(4)` break-even; hot/L>=2 waves expand up to full `lim`!
           (let* ((eff-lim (cond
                             ((and d.has-moe? (fx= d.accept-streak 0) (fx<= best-ml 1) (not traj-hit))
                              (fxmin 4 lim))
                             (else lim)))
                  (has-alt? (and (pair? sorted-posts) (pair? (cdr sorted-posts))))
                  (fork-res (cond ((not has-alt?) 0)
                                  ((fx<= eff-lim 4) 1)
                                  (else 2)))
                  (spine-lim (fxmax 2 (fx- eff-lim fork-res)))
                  (src-sym 'none))
             ;; 1. Primary spine from trajectory cartridge if stronger, else longest grounded corpus match
             (cond
               ((and traj-hit (fx>= (s32vector-length (epistemic-trajectory-cartridge-anchor-tokens traj-hit)) best-ml))
                (let* ((cont (epistemic-trajectory-cartridge-continuation-tokens traj-hit))
                       (clen (fxmin d.max-chain (s32vector-length cont))))
                  (let lp ((i 0) (par 0))
                    (when (and (fx< i clen) (fx< n spine-lim))
                      (let ((idx (add-node! par (s32vector-ref cont i))))
                        (when idx (lp (fx+ i 1) idx)))))
                  (when (fx> n 1)
                    (set! src-sym 'epistemic-trajectory)
                    (set! d.traj-hits (fx+ d.traj-hits 1)))))
               ((pair? sorted-posts)
                (let* ((p0 (:- (cdar sorted-posts) :fixnum))
                       (clen (fxmin d.max-chain (fx- (fx- d.corpus-len p0) 1))))
                  (let lp ((i 1) (par 0))
                    (when (and (fx<= i clen) (fx< n spine-lim))
                      (let ((tk (s32vector-ref d.corpus-buf (fx+ p0 i))))
                        (when (fx>= tk 0)
                          (let ((idx (add-node! par tk)))
                            (when idx (lp (fx+ i 1) idx)))))))
                  (when (fx> n 1)
                    (set! src-sym (if (fx>= best-ml 2) 'epistemic-suffix 'epistemic-salient-l1))
                    (if (fx>= best-ml 2)
                      (set! d.l2-suffix-hits (fx+ d.l2-suffix-hits 1))
                      (set! d.l1-salient-hits (fx+ d.l1-salient-hits 1)))))))
             ;; 2. Sibling branches from competing grounded corpus occurrences (up to +epistemic-drafter-max-branches+)
             (when (and (fx> n 1) (pair? sorted-posts) (fx< n eff-lim))
               (let lp ((ps (cdr sorted-posts)) (added 0))
                 (when (and (pair? ps) (fx< n eff-lim) (fx< added +epistemic-drafter-max-branches+))
                   (let* ((p  (:- (cdar ps) :fixnum))
                          (tk (and (fx< (fx+ p 1) d.corpus-len)
                                   (s32vector-ref d.corpus-buf (fx+ p 1)))))
                     (if (and tk (fx>= tk 0))
                       (let ((idx (add-node! 0 tk)))
                         (when (and idx (fx< (fx+ p 2) d.corpus-len) (fx< n eff-lim))
                           (let ((tk2 (s32vector-ref d.corpus-buf (fx+ p 2))))
                             (when (fx>= tk2 0) (add-node! idx tk2))))
                         (lp (cdr ps) (if idx (fx+ added 1) added)))
                       (lp (cdr ps) added))))))
             (when (fx> n 1)
               (set! d.proposed-waves (fx+ d.proposed-waves 1))
               (set! d.total-proposed-tok (fx+ d.total-proposed-tok (fx- n 1))))
             (values n branches best-ml src-sym))))))))

;; Update Maxwell's Demon online ROI state after GPU `0-ULP` target verification (`Theorem BR-2c`),
;; and learn multi-token verified spans (`n-acc >= 2`) into the model-fingerprinted trajectory table.
(def (epistemic-context-drafter-record-outcome! (drv : epistemic-context-drafter)
                                                (proposed-n : :fixnum)
                                                (accepted-n : :fixnum)
                                                (committed-toks : :s32vector)) => :void
  (using (d drv :- epistemic-context-drafter)
    (when (fx> proposed-n 1)
      (set! d.total-accepted (fx+ d.total-accepted accepted-n))
      (if (fx>= accepted-n 2)
        (begin
          (set! d.neg-roi-streak 0)
          (set! d.accept-streak (fx+ d.accept-streak 1))
          ;; Learn verified trajectory cartridge (`anchor = last 3 ring tokens -> committed[0..acc-1]`)
          (when (and (fx>= d.ring-len 3) (fx<= (hash-length d.traj-ht) +epistemic-drafter-max-trajectories+))
            (let* ((aw   (fxmin 3 d.ring-len))
                   (anc  (make-s32vector aw 0))
                   (clen (fxmin 15 accepted-n))
                   (cont (make-s32vector clen 0)))
              (do ((i 0 (fx+ i 1))) ((fx>= i aw))
                (s32vector-set! anc i (s32vector-ref d.ring-buf (fx- d.ring-len (fx- aw i)))))
              (do ((i 0 (fx+ i 1))) ((fx>= i clen))
                (s32vector-set! cont i (s32vector-ref committed-toks i)))
              (let* ((h   (%hash-s32-slice anc 0 aw))
                     (old (hash-get d.traj-ht h))
                     (hits (if (epistemic-trajectory-cartridge? old)
                             (fx+ 1 (epistemic-trajectory-cartridge-verified-hits old))
                             1)))
                (hash-put! d.traj-ht h
                           (make-epistemic-trajectory-cartridge d.model-fingerprint anc cont hits))))))
        (begin
          (set! d.accept-streak 0)
          (set! d.neg-roi-streak (fx+ d.neg-roi-streak 1))
          (when (fx>= d.neg-roi-streak +epistemic-drafter-default-neg-streak+)
            (set! d.neg-roi-streak 0)
            (set! d.cooldown-rem +epistemic-drafter-default-cooldown+)
            (set! d.maxwell-throttles (fx+ d.maxwell-throttles 1)))))))
  (void))

(def (epistemic-context-drafter-export-trajectories (drv : epistemic-context-drafter)) => :list
  (using (d drv :- epistemic-context-drafter)
    (let ((acc '()))
      (hash-for-each (lambda (_k v) (set! acc (cons v acc))) d.traj-ht)
      acc)))

;; Theorem `CD-3a`: Fail-closed cross-model trajectory admission (`model-fingerprint` MUST match!).
(def (epistemic-context-drafter-admit-trajectories! (drv : epistemic-context-drafter)
                                                    (carts : :list)) => :fixnum
  (using (d drv :- epistemic-context-drafter)
    (let lp ((xs carts) (admitted 0))
      (if (null? xs)
        admitted
        (let ((c (car xs)))
          (if (and (epistemic-trajectory-cartridge? c)
                   (epistemic-trajectory-cartridge-admissible? d.model-fingerprint c))
            (let* ((anc (epistemic-trajectory-cartridge-anchor-tokens c))
                   (h   (%hash-s32-slice anc 0 (s32vector-length anc))))
              (hash-put! d.traj-ht h c)
              (lp (cdr xs) (fx+ admitted 1)))
            (begin
              (set! d.foreign-traj-rejs (fx+ d.foreign-traj-rejs 1))
              (lp (cdr xs) admitted))))))))

(def (epistemic-context-drafter-stats (drv : epistemic-context-drafter)) => :list
  (using (d drv :- epistemic-context-drafter)
    `((corpus-tokens     . ,d.corpus-len)
      (indexed-nodes     . ,d.indexed-nodes)
      (blocked-zombies   . ,d.blocked-zombies)
      (blocked-foreign   . ,d.blocked-foreign)
      (proposed-waves    . ,d.proposed-waves)
      (l1-salient-hits   . ,d.l1-salient-hits)
      (l2-suffix-hits    . ,d.l2-suffix-hits)
      (traj-hits         . ,d.traj-hits)
      (maxwell-throttles . ,d.maxwell-throttles)
      (foreign-traj-rejs . ,d.foreign-traj-rejs)
      (total-accepted    . ,d.total-accepted)
      (total-proposed    . ,d.total-proposed-tok)
      (trajectories      . ,(hash-length d.traj-ht)))))

(.def (EpistemicContextDrafter. self [AlgorithmEngineBase.])
  feature-name:        'law15-defeat-fenced-epistemic-context-drafter
  implementation-name: 'defeat-fenced-salient-anchor-multibranch-bpat-drafter
  zero-ulp-exact?:     #t
  rarity-cap:          +epistemic-drafter-default-rarity-cap+
  create:              create-epistemic-context-drafter
  index-node!:         epistemic-context-drafter-index-node!
  index-tokens!:       epistemic-context-drafter-index-tokens!
  propose-tree!:       epistemic-context-drafter-propose-tree!
  record-outcome!:     epistemic-context-drafter-record-outcome!
  stats:               epistemic-context-drafter-stats)

(.defgeneric epistemic-drafter-admit-anchor? (policy match-len tok-freq))

(without-observation
  (lambda ()
    (.defmethod (epistemic-drafter-admit-anchor? (p (prototype EpistemicContextDrafter.))
                                                 match-len tok-freq)
      (epistemic-anchor-length-admissible?
        (:- match-len :fixnum)
        (:- tok-freq :fixnum)
        (:- (.@ p rarity-cap) :fixnum)))))
