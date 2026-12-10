;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver
;;; Feature:   Unified Post-Bandwidth Tree-First `V ∪ J`, `R1` Structural Grammar
;;;            Zero-DRAM Forced Strides, Campaign 2A CEGAR, & Campaign 2B Sparse MoE
;;;            (ADR-0243 Campaigns 1–4 + ADR-0244 Campaigns 5–8).
;;;
;;; Architecture (zero legacy bandwidth-bound paths):
;;;   1. `multi-branch-draft-pool`: bounded trigram `(p2, p1, cur) -> chain` +
;;;      top-3 multi-continuation bigram `(p1, cur) -> [branch1, branch2, branch3]`
;;;      context index seeded from prompt & multi-turn trajectory.
;;;   2. `jacobi-build-multibranch-tree-v!`: builds true branching DAG trees `V`
;;;      (`is_tree = 1`, zero duplicate `(parent, tok)` siblings, Zero-Blit GDN
;;;      `<= 8`, pure-attention `<= 16`) fusing trigram/bigram spines, competing
;;;      bigram sibling forks, `StructuralGrammarOracleIface` soft closed-set
;;;      branches, and pluggable `SubMsDraftSlotIface` (`ShadowDraftMtpDriver.`).
;;;   3. `PostBandwidthWaveDriver.` (`post-bandwidth-wave-session`): unifies:
;;;      - Regime 1 (`R1` Hard-Certified): `|O(C)| == 1` zero-DRAM forced strides
;;;        coalesced via `gpu-prog-sync-forced-span!` (`run-lmhead = 1`);
;;;      - Regime 2 (`V ∪ J` Multi-Branch Tree): single-wave tree verification +
;;;        Gap `G4` MoE confinement + Zero-Blit Tree-WY GDN replay;
;;;      - Regime 3 (Pure Prose `B = 1`): Campaign 2B `MoECertifiedSparseDriver.`
;;;        (explicit KV-drift policy) or Campaign 2A `cegar-live-session` (SRFI-226
;;;        early exit + exact AMX tail flush), strictly enforcing Gap `G5`
;;;        canonical flush order (`early-exit-tail -> r1-lazy-sync -> wave`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(import :std/interface
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/emmu-kv/types
        "../../device-program.ss"
        "../../graph-dispatch-encoder.ss"
        "../../metal-wave-actuator.ss"
        "../../exact-lmhead-pruner.ss"
        "../../cegar-early-exit-driver.ss"
        "../../moe-certified-sparse-driver.ss"
        "../structural-grammar/types.ss"
        "types.ss"
        "engine.ss"
        "metal-driver.ss")

(export
  ;; 1. Multi-Branch Trigram + Top-3 Bigram Context Pool
  +mb-pool-max-branches+
  +mb-pool-max-chain+
  +mb-pool-default-cap+
  (struct-out multi-branch-draft-pool)
  create-multi-branch-draft-pool
  mb-pool-reset!
  mb-pool-seed-tokens!
  mb-pool-observe-token!
  mb-pool-observe-pair!
  mb-pool-query-trigram
  mb-pool-query-bigram-branches
  mb-pool-stats

  ;; 2. True Multi-Branch Tree-First `V` Builder (`is_tree = 1`)
  jacobi-build-multibranch-tree-v!

  ;; 3. Unified Post-Bandwidth Wave Session (`R1` + Tree `V ∪ J` + CEGAR + MoE Sparse)
  (struct-out post-bandwidth-wave-session)
  create-post-bandwidth-wave-session
  pb-session-reset!
  pb-session-seed-tokens!
  pb-session-attach-grammar!
  pb-session-flush!
  pb-session-step!
  pb-session-stats
  PostBandwidthWaveDriver.)

(def +mb-pool-max-branches+ 3)
(def +mb-pool-max-chain+    6)
(def +mb-pool-default-cap+  1024)

(def (%now-us) => :flonum
  (fl* (time->seconds (current-time)) 1000000.0))

;; Hash helpers for exact integer keys (fit in positive fixnum range).
(def (%trigram-key (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum)) => :fixnum
  (let* ((a  (fxand p2 #x3FFFF))
         (b  (fxand p1 #x3FFFF))
         (c  (fxand cur #x3FFFF))
         (h1 (fxand (fxxor (fx* a 1000003) (fx* b 9176)) #x3FFFFFFF))
         (h2 (fxxor (fx* h1 1000033) c)))
    (fxand h2 #x3FFFFFFF)))

(def (%bigram-key2 (p1 : :fixnum) (cur : :fixnum)) => :fixnum
  (fxand (fxxor (fx* (fxand p1 #x3FFFF) 1000003) (fxand cur #x3FFFF)) #x3FFFFFFF))

;; ============================================================================
;; 1. Multi-Branch Trigram + Top-3 Bigram Context Pool
;; ============================================================================

(defstruct multi-branch-draft-pool
  ((trigrams      : :t)         ;; fixnum hash-table: key -> s32vector (continuation up to 6)
   (bigrams       : :t)         ;; fixnum hash-table: key -> list of up to 3 s32vectors (MRU, distinct [0])
   (max-entries   : :fixnum)
   (ring          : :s32vector) ;; rolling 16-token context window
   (ring-len      : :fixnum)
   (trigram-ins   : :fixnum)
   (bigram-ins    : :fixnum)
   (trigram-hits  : :fixnum)
   (bigram-hits   : :fixnum))
  transparent: #t
  final: #t)

(def (create-multi-branch-draft-pool (max-entries : :fixnum := +mb-pool-default-cap+))
  => multi-branch-draft-pool
  (make-multi-branch-draft-pool
    (make-hash-table-eqv)
    (make-hash-table-eqv)
    (fxmax 64 max-entries)
    (make-s32vector 16 -1)
    0 0 0 0 0))

(def (mb-pool-reset! (pool : multi-branch-draft-pool)) => :void
  (using (p pool :- multi-branch-draft-pool)
    (hash-clear! p.trigrams)
    (hash-clear! p.bigrams)
    (do ((i 0 (fx+ i 1))) ((fx>= i 16)) (s32vector-set! p.ring i -1))
    (set! p.ring-len 0)
    (set! p.trigram-ins 0)
    (set! p.bigram-ins 0)
    (set! p.trigram-hits 0)
    (set! p.bigram-hits 0))
  (void))

(def (%copy-s32-slice (src : :s32vector) (off : :fixnum) (len : :fixnum)) => :s32vector
  (let ((out (make-s32vector len 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i len) out)
      (s32vector-set! out i (s32vector-ref src (fx+ off i))))))

(def (%mb-put-trigram! (p : multi-branch-draft-pool)
                       (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum)
                       (chain : :s32vector)) => :void
  (when (and (fx>= p2 0) (fx>= p1 0) (fx>= cur 0) (fx> (s32vector-length chain) 0))
    (when (fx>= (hash-length p.trigrams) p.max-entries)
      (hash-clear! p.trigrams))
    (hash-put! p.trigrams (%trigram-key p2 p1 cur) chain)
    (set! p.trigram-ins (fx+ p.trigram-ins 1)))
  (void))

;; Retain up to `+mb-pool-max-branches+` distinct first-token continuations per `(p1, cur)`
;; in MRU order so branching trees can explore competing alternatives simultaneously!
(def (%mb-put-bigram! (p : multi-branch-draft-pool)
                      (p1 : :fixnum) (cur : :fixnum)
                      (chain : :s32vector)) => :void
  (when (and (fx>= p1 0) (fx>= cur 0) (fx> (s32vector-length chain) 0))
    (when (fx>= (hash-length p.bigrams) p.max-entries)
      (hash-clear! p.bigrams))
    (let* ((k    (%bigram-key2 p1 cur))
           (t0   (s32vector-ref chain 0))
           (prev (hash-get p.bigrams k))
           (kept (if (list? prev)
                   (let lp ((xs prev) (acc '()) (cnt 0))
                     (cond
                       ((or (null? xs) (fx>= cnt (fx- +mb-pool-max-branches+ 1)))
                        (reverse acc))
                       ((and (s32vector? (car xs))
                             (fx> (s32vector-length (car xs)) 0)
                             (not (fx= (s32vector-ref (car xs) 0) t0)))
                        (lp (cdr xs) (cons (car xs) acc) (fx+ cnt 1)))
                       (else (lp (cdr xs) acc cnt))))
                   '())))
      (hash-put! p.bigrams k (cons chain kept))
      (set! p.bigram-ins (fx+ p.bigram-ins 1))))
  (void))

(def (mb-pool-observe-pair! (pool : multi-branch-draft-pool)
                            (p1 : :fixnum) (cur : :fixnum) (nxt : :fixnum)) => :void
  (when (and (fx>= p1 0) (fx>= cur 0) (fx>= nxt 0))
    (%mb-put-bigram! pool p1 cur (s32vector nxt)))
  (void))

(def (mb-pool-observe-token! (pool : multi-branch-draft-pool) (tok : :fixnum)) => :void
  (using (p pool :- multi-branch-draft-pool)
    (when (fx>= tok 0)
      (let ((len p.ring-len)
            (rg  p.ring))
        (if (fx< len 16)
          (begin
            (s32vector-set! rg len tok)
            (set! p.ring-len (fx+ len 1)))
          (begin
            (do ((i 0 (fx+ i 1))) ((fx>= i 15))
              (s32vector-set! rg i (s32vector-ref rg (fx+ i 1))))
            (s32vector-set! rg 15 tok)))
        (let ((n p.ring-len))
          ;; Update bigrams ending at `tok` for windows of length 1..6.
          (do ((s (fxmax 0 (fx- n (fx+ 2 +mb-pool-max-chain+))) (fx+ s 1)))
              ((fx>= s (fx- n 2)))
            (let* ((rem (fxmin +mb-pool-max-chain+ (fx- n (fx+ s 2))))
                   (ch  (%copy-s32-slice rg (fx+ s 2) rem)))
              (%mb-put-bigram! p (s32vector-ref rg s) (s32vector-ref rg (fx+ s 1)) ch)))
          ;; Update trigrams ending at `tok` for windows of length 1..6.
          (do ((s (fxmax 0 (fx- n (fx+ 3 +mb-pool-max-chain+))) (fx+ s 1)))
              ((fx>= s (fx- n 3)))
            (let* ((rem (fxmin +mb-pool-max-chain+ (fx- n (fx+ s 3))))
                   (ch  (%copy-s32-slice rg (fx+ s 3) rem)))
              (%mb-put-trigram! p (s32vector-ref rg s) (s32vector-ref rg (fx+ s 1))
                                (s32vector-ref rg (fx+ s 2)) ch)))))))
  (void))

(def (%any-seq->s32 toks) => :s32vector
  (cond
    ((s32vector? toks) (:- toks :s32vector))
    ((vector? toks)
     (let* ((n (vector-length toks)) (sv (make-s32vector n 0)))
       (do ((i 0 (fx+ i 1))) ((fx>= i n))
         (s32vector-set! sv i (:- (vector-ref toks i) :fixnum)))
       sv))
    ((list? toks)
     (let* ((n (length toks)) (sv (make-s32vector n 0)))
       (let lp ((xs toks) (i 0))
         (when (pair? xs)
           (s32vector-set! sv i (:- (car xs) :fixnum))
           (lp (cdr xs) (fx+ i 1))))
       sv))
    (else (make-s32vector 0 0))))

(def (mb-pool-seed-tokens! (pool : multi-branch-draft-pool) toks) => :fixnum
  (using (p pool :- multi-branch-draft-pool)
    (let* ((vec (%any-seq->s32 toks))
           (n   (s32vector-length vec))
           (ins 0))
      (do ((i 1 (fx+ i 1))) ((fx>= i (fx- n 1)))
        (let* ((rem (fxmin +mb-pool-max-chain+ (fx- (fx- n i) 1)))
               (ch  (%copy-s32-slice vec (fx+ i 1) rem)))
          (%mb-put-bigram! p (s32vector-ref vec (fx- i 1)) (s32vector-ref vec i) ch)
          (set! ins (fx+ ins 1))
          (when (fx>= i 2)
            (%mb-put-trigram! p (s32vector-ref vec (fx- i 2))
                              (s32vector-ref vec (fx- i 1))
                              (s32vector-ref vec i) ch))))
      (let* ((keep (fxmin 16 n))
             (off  (fx- n keep)))
        (do ((k 0 (fx+ k 1))) ((fx>= k keep))
          (s32vector-set! p.ring k (s32vector-ref vec (fx+ off k))))
        (set! p.ring-len keep))
      ins)))

(def (mb-pool-query-trigram (pool : multi-branch-draft-pool)
                            (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum))
  (using (p pool :- multi-branch-draft-pool)
    (if (or (fx< p2 0) (fx< p1 0) (fx< cur 0))
      #f
      (let ((hit (hash-get p.trigrams (%trigram-key p2 p1 cur))))
        (if (and (s32vector? hit) (fx> (s32vector-length hit) 0))
          (begin
            (set! p.trigram-hits (fx+ p.trigram-hits 1))
            hit)
          #f)))))

(def (mb-pool-query-bigram-branches (pool : multi-branch-draft-pool)
                                    (p1 : :fixnum) (cur : :fixnum)) => :list
  (using (p pool :- multi-branch-draft-pool)
    (if (or (fx< p1 0) (fx< cur 0))
      '()
      (let ((hit (hash-get p.bigrams (%bigram-key2 p1 cur))))
        (if (and (list? hit) (pair? hit))
          (begin
            (set! p.bigram-hits (fx+ p.bigram-hits 1))
            hit)
          '())))))

(def (mb-pool-stats (pool : multi-branch-draft-pool)) => :list
  (using (p pool :- multi-branch-draft-pool)
    `((trigram-keys . ,(hash-length p.trigrams))
      (bigram-keys  . ,(hash-length p.bigrams))
      (trigram-ins  . ,p.trigram-ins)
      (bigram-ins   . ,p.bigram-ins)
      (trigram-hits . ,p.trigram-hits)
      (bigram-hits  . ,p.bigram-hits))))

;; ============================================================================
;; 2. True Multi-Branch Tree-First `V` Builder (`is_tree = 1`)
;; ============================================================================

;; Construct a strictly valid topological branching tree `V` (`[0 .. v-n)`)
;; anchored at `root-tok` (`parent[0] = -1`, `0 <= parent[i] < i`, zero duplicate
;; `(parent, tok)` sibling pairs) bounded by hardware Zero-Blit capacity
;; (`<= 8` on recurrent GDN Tree-WY, `<= 16` on pure-attention).
;; Returns `(values v-n branch-count grammar-nodes-added)`.
(def (jacobi-build-multibranch-tree-v! (pool : multi-branch-draft-pool)
                                       (p2 : :fixnum)
                                       (p1 : :fixnum)
                                       (root-tok : :fixnum)
                                       (out-toks : :s32vector)
                                       (out-pars : :s32vector)
                                       (cap : :fixnum)
                                       (has-rec? : :boolean)
                                       (grammar-opt #f)
                                       (sub-ms-slot-opt #f)
                                       (roi-budget : :fixnum := 0))
  (let* ((hw-lim (if has-rec? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+))
         (lim    (fxmax 1 (fxmin (fxmin cap hw-lim)
                                 (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
         (n      1)
         (branches 0)
         (gram-n 0))
    (s32vector-set! out-toks 0 root-tok)
    (s32vector-set! out-pars 0 -1)
    (letrec ((has-child?
               (lambda ((par : :fixnum) (tok : :fixnum)) => :boolean
                 (let lp ((i (fx+ par 1))) => :boolean
                   (cond
                     ((fx>= i n) #f)
                     ((and (fx= (s32vector-ref out-pars i) par)
                           (fx= (s32vector-ref out-toks i) tok))
                      #t)
                     (else (lp (fx+ i 1)))))))
             (child-count
               (lambda ((par : :fixnum)) => :fixnum
                 (let lp ((i (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                   (if (fx>= i n)
                     c
                     (lp (fx+ i 1) (if (fx= (s32vector-ref out-pars i) par) (fx+ c 1) c))))))
             (add-node!
               (lambda ((par : :fixnum) (tok : :fixnum))
                 (if (or (fx>= n lim) (fx< par 0) (fx>= par n) (fx< tok 0) (has-child? par tok))
                   #f
                   (let ((idx n)
                         (prev-c (child-count par)))
                     (s32vector-set! out-toks idx tok)
                     (s32vector-set! out-pars idx par)
                     (set! n (fx+ n 1))
                     (when (fx> prev-c 0)
                       (set! branches (fx+ branches 1)))
                     idx))))
             (append-chain!
               (lambda ((start-par : :fixnum) (vec : :s32vector) (max-k : :fixnum)) => :fixnum
                 (let ((vlen (fxmin max-k (s32vector-length vec))))
                   (let lp ((i 0) (par start-par :- :fixnum)) => :fixnum
                     (if (or (fx>= i vlen) (fx>= n lim))
                       par
                       (let ((idx (add-node! par (s32vector-ref vec i))))
                         (if idx (lp (fx+ i 1) (:- idx :fixnum)) par))))))))
      (if (fx<= lim 1)
        (values 1 0 0)
        (let* ((root-bg   (mb-pool-query-bigram-branches pool p1 root-tok))
               (root-tg   (mb-pool-query-trigram pool p2 p1 root-tok))
               (g-buf     (if (and grammar-opt (StructuralGrammarOracleIface? grammar-opt))
                            (make-s32vector 8 0)
                            #f))
               (g-forced  (if g-buf
                            (fxmax 0 (fxmin 8 (:- (StructuralGrammarOracleIface-probe-forced-span!
                                                    grammar-opt root-tok g-buf 8)
                                                  :fixnum)))
                            0))
               (g-closed-buf (if g-buf (make-s32vector 8 0) #f))
               (g-closed  (if g-closed-buf
                            (fxmax 0 (fxmin 8 (:- (StructuralGrammarOracleIface-probe-closed-set!
                                                    grammar-opt root-tok g-closed-buf 8)
                                                  :fixnum)))
                            0))
               (strong-bg? (and (pair? root-bg)
                                (s32vector? (car root-bg))
                                (fx>= (s32vector-length (car root-bg)) 2)))
               (skip-weak-prose? (and (fx= roi-budget 0)
                                      (not root-tg)
                                      (not strong-bg?)
                                      (fx= g-forced 0)
                                      (fx= g-closed 0))))
          (if skip-weak-prose?
            (values 1 0 0)
            (let* ((has-alt?  (or (fx> (length root-bg) 1) (fx> g-closed 1)))
                   ;; Reserve branching slots when competing continuations exist so the
                   ;; primary spine never starves sibling alternatives!
                   (fork-res  (cond
                                ((not has-alt?) 0)
                                ((fx<= lim 4)   1)
                                ((fx<= lim 8)   2)
                                (else           4)))
                   (spine-lim (fxmax 2 (fx- lim fork-res)))
                   (spine-nodes (make-s32vector lim 0))
                   (spine-len 1))
          (s32vector-set! spine-nodes 0 0)
          ;; 1. Primary spine: soft forced grammar chain (if present) OR multi-hop trigram/bigram!
          (if (fx> g-forced 0)
            (let lp ((i 0) (par 0))
              (when (and (fx< i g-forced) (fx< n spine-lim))
                (let ((idx (add-node! par (s32vector-ref g-buf i))))
                  (when idx
                    (set! gram-n (fx+ gram-n 1))
                    (s32vector-set! spine-nodes spine-len idx)
                    (set! spine-len (fx+ spine-len 1))
                    (lp (fx+ i 1) idx)))))
            ;; Multi-hop exact trigram -> top-1 bigram spine (up to 8 hops!)
            (let hop ((q2 p2) (q1 p1) (q0 root-tok) (par 0) (hops 0))
              (when (and (fx< n spine-lim) (fx< hops 8))
                (let* ((tg (mb-pool-query-trigram pool q2 q1 q0))
                       (ch (cond
                             (tg tg)
                             (else
                              (let ((bgs (mb-pool-query-bigram-branches pool q1 q0)))
                                (and (pair? bgs) (car bgs)))))))
                  (when (and (s32vector? ch) (fx> (s32vector-length ch) 0))
                    (let ((clen (s32vector-length ch)))
                      (let lp ((i 0) (cp par) (c2 q2) (c1 q1) (c0 q0))
                        (if (or (fx>= i clen) (fx>= n spine-lim))
                          (when (not (fx= cp par))
                            (hop c2 c1 c0 cp (fx+ hops 1)))
                          (let* ((tk  (s32vector-ref ch i))
                                 (idx (add-node! cp tk)))
                            (if idx
                              (begin
                                (s32vector-set! spine-nodes spine-len idx)
                                (set! spine-len (fx+ spine-len 1))
                                (lp (fx+ i 1) idx c1 c0 tk))
                              (when (not (fx= cp par))
                                (hop c2 c1 c0 cp (fx+ hops 1)))))))))))))
          ;; 2. Root sibling forks from multi-continuation bigram pool (branches #2, #3)!
          (when (and (pair? root-bg) (fx< n lim))
            (for-each
              (lambda (ch)
                (when (and (s32vector? ch) (fx> (s32vector-length ch) 0) (fx< n lim))
                  (let ((idx (add-node! 0 (s32vector-ref ch 0))))
                    (when (and idx (fx> (s32vector-length ch) 1) (fx< n lim))
                      (add-node! idx (s32vector-ref ch 1))))))
              root-bg))
          ;; 3. Root structural grammar closed-set branches (`StructuralGrammarOracleIface`)!
          (when (and (fx> g-closed 0) (fx< n lim))
            (let ((g-take (fxmin g-closed (if (fx<= lim 8) 3 5))))
              (do ((i 0 (fx+ i 1))) ((or (fx>= i g-take) (fx>= n lim)))
                (when (add-node! 0 (s32vector-ref g-closed-buf i))
                  (set! gram-n (fx+ gram-n 1))))))
          ;; 4. Internal spine bifurcation forks (depth >= 1) when slots remain!
          (when (and (fx>= spine-len 2) (fx< n lim))
            (do ((si 1 (fx+ si 1))) ((or (fx>= si spine-len) (fx>= n lim)))
              (let* ((s-idx (s32vector-ref spine-nodes si))
                     (p-idx (s32vector-ref out-pars s-idx))
                     (bgs   (mb-pool-query-bigram-branches
                              pool (s32vector-ref out-toks p-idx) (s32vector-ref out-toks s-idx))))
                (when (and (pair? bgs) (pair? (cdr bgs)))
                  (let ((alt (cadr bgs)))
                    (when (and (s32vector? alt) (fx> (s32vector-length alt) 0))
                      (add-node! s-idx (s32vector-ref alt 0))))))))
          ;; 5. ROI-gated `SubMsDraftSlotIface` (`ShadowDraftMtpDriver.`) chain when spine is empty!
          (when (and (fx= n 1) (fx> roi-budget 0)
                     sub-ms-slot-opt (SubMsDraftSlotIface? sub-ms-slot-opt))
            (let* ((want  (fxmin 3 (fx- lim 1)))
                   (s-tmp (make-s32vector want 0))
                   (sn    (fxmax 0 (fxmin want
                                          (:- (SubMsDraftSlotIface-propose-lookahead!
                                                sub-ms-slot-opt root-tok s-tmp want)
                                              :fixnum)))))
              (append-chain! 0 s-tmp sn)))
          (values n branches gram-n))))))))

;; ============================================================================
;; 3. Unified Post-Bandwidth Wave Session (`R1` + Tree `V ∪ J` + CEGAR + Sparse MoE)
;; ============================================================================

(defstruct post-bandwidth-wave-session
  ((jdrv              : jacobi-metal-driver)
   (mb-pool           : multi-branch-draft-pool)
   (grammar-opt       : :t)       ;; optional `StructuralGrammarOracleIface`
   (grammar-hard-r1?  : :boolean) ;; `#t` = R1 0-DRAM forced strides; `#f` = unconstrained 0-ULP soft branching
   (moe-sparse-opt    : :t)       ;; optional `moe-certified-sparse-driver` (Campaign 2B)
   (cegar-opt         : :t)       ;; optional `cegar-live-session` (Campaign 2A)
   (v-toks-buf        : :s32vector)
   (v-pars-buf        : :s32vector)
   (r1-probe-buf      : :s32vector)
   (r1-sync-buf       : :s32vector)
   (meta4             : :u32vector)
   (prev2-tok         : :fixnum)
   (prev1-tok         : :fixnum)
   (step-seed         : :fixnum)
   ;; Telemetry
   (total-waves       : :fixnum)
   (total-tokens      : :fixnum)
   (r1-hard-waves     : :fixnum)
   (r1-forced-tokens  : :fixnum)
   (tree-branch-waves : :fixnum)
   (tree-branch-wins  : :fixnum)
   (grammar-tree-nodes : :fixnum)
   (moe-sparse-b1-steps : :fixnum)
   (cegar-b1-steps    : :fixnum)
   (g5-tail-flushes   : :fixnum))
  transparent: #t
  final: #t)

(def (create-post-bandwidth-wave-session (jdrv : jacobi-metal-driver)
                                         grammar-opt:      (grammar-opt #f)
                                         grammar-hard-r1?: (grammar-hard-r1? #f)
                                         moe-sparse-opt:   (moe-sparse-opt #f)
                                         cegar-opt:        (cegar-opt #f)
                                         pool-cap:         (pool-cap : :fixnum := +mb-pool-default-cap+))
  => post-bandwidth-wave-session
  (make-post-bandwidth-wave-session
    jdrv
    (create-multi-branch-draft-pool pool-cap)
    (and grammar-opt (StructuralGrammarOracleIface? grammar-opt) grammar-opt)
    (and grammar-hard-r1? #t)
    (and (moe-certified-sparse-driver? moe-sparse-opt) moe-sparse-opt)
    (and (cegar-live-session? cegar-opt) cegar-opt)
    (make-s32vector 16 0)
    (make-s32vector 16 -1)
    (make-s32vector 32 0)
    (make-s32vector 33 0)
    (make-u32vector 4 0)
    -1 -1 1
    0 0 0 0 0 0 0 0 0 0))

(def (pb-session-attach-grammar! (sess : post-bandwidth-wave-session)
                                 grammar-opt
                                 (hard-r1? : :boolean := #f)) => :void
  (using (s sess :- post-bandwidth-wave-session)
    (set! s.grammar-opt (and grammar-opt (StructuralGrammarOracleIface? grammar-opt) grammar-opt))
    (set! s.grammar-hard-r1? hard-r1?))
  (void))

(def (pb-session-flush! (sess : post-bandwidth-wave-session)) => :fixnum
  (using (s sess :- post-bandwidth-wave-session)
    (if (and s.cegar-opt (cegar-live-has-pending-tail? s.cegar-opt))
      (let ((fl (cegar-canonical-flush-before-r1-or-wave! s.cegar-opt)))
        (when (fx> fl 0)
          (set! s.g5-tail-flushes (fx+ s.g5-tail-flushes 1)))
        fl)
      0)))

(def (pb-session-reset! (sess : post-bandwidth-wave-session) (init-budget : :fixnum := 1)) => :void
  (using (s sess :- post-bandwidth-wave-session)
    (pb-session-flush! s)
    (jacobi-metal-driver-reset! s.jdrv init-budget)
    (mb-pool-reset! s.mb-pool)
    (when s.grammar-opt (StructuralGrammarOracleIface-reset-oracle! s.grammar-opt))
    (when s.moe-sparse-opt (moe-sparse-driver-reset-stats! s.moe-sparse-opt))
    (when s.cegar-opt (cegar-live-reset! s.cegar-opt))
    (set! s.prev2-tok -1)
    (set! s.prev1-tok -1)
    (set! s.step-seed 1)
    (set! s.total-waves 0)
    (set! s.total-tokens 0)
    (set! s.r1-hard-waves 0)
    (set! s.r1-forced-tokens 0)
    (set! s.tree-branch-waves 0)
    (set! s.tree-branch-wins 0)
    (set! s.grammar-tree-nodes 0)
    (set! s.moe-sparse-b1-steps 0)
    (set! s.cegar-b1-steps 0)
    (set! s.g5-tail-flushes 0))
  (void))

(def (pb-session-seed-tokens! (sess : post-bandwidth-wave-session) toks) => :fixnum
  (using (s sess :- post-bandwidth-wave-session)
    (let* ((vec (%any-seq->s32 toks))
           (n   (s32vector-length vec)))
      (jacobi-metal-seed-tokens! s.jdrv vec)
      (let ((ins (mb-pool-seed-tokens! s.mb-pool vec)))
        (when (fx>= n 3) (set! s.prev2-tok (s32vector-ref vec (fx- n 3))))
        (when (fx>= n 2) (set! s.prev1-tok (s32vector-ref vec (fx- n 2))))
        ins))))

(def (%pb-record-emitted! (s : post-bandwidth-wave-session)
                          (cur-tok : :fixnum)
                          (out-accepted : :s32vector)
                          (n-acc : :fixnum)) => :void
  (when (fx> n-acc 0)
    (when (fx= (multi-branch-draft-pool-ring-len s.mb-pool) 0)
      (mb-pool-observe-token! s.mb-pool cur-tok))
    ;; Advance `prev2-tok` / `prev1-tok` to the two tokens strictly PRECEDING
    ;; the next wave's `cur-tok = out-accepted[n-acc - 1]`!
    (let ((old-p1 s.prev1-tok))
      (do ((i 0 (fx+ i 1))) ((fx>= i n-acc))
        (let ((tk (s32vector-ref out-accepted i)))
          (mb-pool-observe-token! s.mb-pool tk)
          (when s.grammar-opt
            (StructuralGrammarOracleIface-advance-token! s.grammar-opt tk))))
      (cond
        ((fx= n-acc 1)
         (set! s.prev2-tok old-p1)
         (set! s.prev1-tok cur-tok))
        ((fx= n-acc 2)
         (set! s.prev2-tok cur-tok)
         (set! s.prev1-tok (s32vector-ref out-accepted 0)))
        (else
         (set! s.prev2-tok (s32vector-ref out-accepted (fx- n-acc 3)))
         (set! s.prev1-tok (s32vector-ref out-accepted (fx- n-acc 2)))))))
  (void))

;; Execute ONE unified post-bandwidth decode step (`R1` forced stride -> Multi-Branch
;; Tree `V ∪ J` -> Pure-Prose Certified MoE Sparse / CEGAR Early-Exit).
;; Writes committed tokens into `out-accepted[0 .. n-acc-1]` and returns
;; `(values n-acc nan-inf regime-sym)`.
(def (pb-session-step! (sess : post-bandwidth-wave-session)
                       (cur-tok : :fixnum)
                       (out-accepted : :s32vector)
                       (max-emit : :fixnum := 16))
  (using (s sess :- post-bandwidth-wave-session)
    (let* ((d       s.jdrv)
           (prog    (jacobi-metal-driver-prog d))
           (tenc    (jacobi-metal-driver-tenc d))
           (has-r?  (jacobi-metal-driver-has-rec? d))
           (pos0    (gpu-prog-pos prog))
           (max-seq (gpu-prog-max-seq prog))
           (room    (fxmax 1 (fxmin max-emit (fxmin (s32vector-length out-accepted) (fx- max-seq pos0)))))
           (t0      (%now-us)))
      ;; Regime 1: `R1` Hard-Certified Zero-DRAM Forced Stride (`|O(C)| == 1`)!
      (let ((r1-k (if (and s.grammar-opt s.grammar-hard-r1? (fx> room 1))
                    (fxmax 0 (fxmin (fxmin 31 (fx- room 1))
                                    (:- (StructuralGrammarOracleIface-probe-forced-span!
                                          s.grammar-opt cur-tok s.r1-probe-buf 31)
                                        :fixnum)))
                    0)))
        (if (fx> r1-k 0)
          (begin
            ;; Gap G5 Canonical Flush Order: `Tail -> R1-Lazy-Sync -> Wave`!
            (pb-session-flush! s)
            (s32vector-set! s.r1-sync-buf 0 cur-tok)
            (do ((i 0 (fx+ i 1))) ((fx>= i r1-k))
              (let ((ft (s32vector-ref s.r1-probe-buf i)))
                (s32vector-set! s.r1-sync-buf (fx+ i 1) ft)
                (s32vector-set! out-accepted i ft)))
            (let* ((want-lm? (fx< r1-k room))
                   (sync-n   (fx+ r1-k 1))
                   (nt       (gpu-prog-sync-forced-span! prog tenc s.r1-sync-buf sync-n (if want-lm? 1 0))))
              (if (fx< nt 0)
                (values 0 1 'r1-error)
                (let* ((n-em (if want-lm? (fx+ r1-k 1) r1-k))
                       (w-us (flmax 1.0 (fl- (%now-us) t0))))
                  (when want-lm? (s32vector-set! out-accepted r1-k nt))
                  (%pb-record-emitted! s cur-tok out-accepted n-em)
                  (jacobi-metal-observe-external-tokens! d cur-tok out-accepted n-em w-us)
                  (set! s.r1-hard-waves (fx+ s.r1-hard-waves 1))
                  (set! s.r1-forced-tokens (fx+ s.r1-forced-tokens r1-k))
                  (set! s.total-waves (fx+ s.total-waves 1))
                  (set! s.total-tokens (fx+ s.total-tokens n-em))
                  (values n-em 0 'r1-forced)))))
          ;; Draft True Multi-Branch Tree `V`!
          (let* ((planner (jacobi-metal-driver-planner d))
                 (budget  (jacobi-lookahead-planner-lookahead-budget planner))
                 (slot    (jacobi-lookahead-planner-sub-ms-slot-opt planner))
                 (v-cap   (fxmin (if has-r? 8 12) room)))
            (let-values (((v-n br-cnt g-nodes)
                          (jacobi-build-multibranch-tree-v!
                            s.mb-pool s.prev2-tok s.prev1-tok cur-tok
                            s.v-toks-buf s.v-pars-buf v-cap has-r?
                            (and s.grammar-opt (not s.grammar-hard-r1?) s.grammar-opt)
                            slot budget)))
              (set! s.grammar-tree-nodes (fx+ s.grammar-tree-nodes g-nodes))
              ;; Check if we are in pure incompressible `B=1` prose (not on a canary wave!)
              (let* ((c-int      (jacobi-lookahead-planner-canary-interval planner))
                     (c-cnt      (jacobi-lookahead-planner-waves-since-shrink planner))
                     (canary-due? (and (fx= budget 0) (fx>= (fx+ c-cnt 1) c-int)))
                     (pure-b1?   (and (fx= v-n 1) (fx= budget 0) (not canary-due?))))
                (cond
                  ;; Regime 3a: Campaign 2B `MoECertifiedSparseDriver.` on MoE pure prose!
                  ((and pure-b1? s.moe-sparse-opt
                        (moe-certified-sparse-driver-supported? s.moe-sparse-opt))
                   (pb-session-flush! s)
                   (let* ((seed s.step-seed)
                          (rc   (moe-sparse-exec-step! s.moe-sparse-opt cur-tok 0.0 seed s.meta4)))
                     (set! s.step-seed (fx+ seed 1))
                     (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                       (values 0 1 'moe-sparse-error)
                       (let ((nt (u32vector-ref s.meta4 0))
                             (w-us (flmax 1.0 (fl- (%now-us) t0))))
                         (s32vector-set! out-accepted 0 nt)
                         (%pb-record-emitted! s cur-tok out-accepted 1)
                         (jacobi-metal-observe-external-tokens! d cur-tok out-accepted 1 w-us)
                         (set! s.moe-sparse-b1-steps (fx+ s.moe-sparse-b1-steps 1))
                         (set! s.total-waves (fx+ s.total-waves 1))
                         (set! s.total-tokens (fx+ s.total-tokens 1))
                         (values 1 0 'moe-sparse-b1)))))
                  ;; Regime 3b: Campaign 2A `cegar-live-session` on dense pure prose!
                  ((and pure-b1? s.cegar-opt (cegar-live-session-supported? s.cegar-opt))
                   (let-values (((nt nanf _ex? _mrg) (cegar-live-exec-step! s.cegar-opt cur-tok #t #t)))
                     (if (or (fx< nt 0) (fx> nanf 0))
                       (values 0 1 'cegar-error)
                       (let ((w-us (flmax 1.0 (fl- (%now-us) t0))))
                         (s32vector-set! out-accepted 0 nt)
                         (%pb-record-emitted! s cur-tok out-accepted 1)
                         (jacobi-metal-observe-external-tokens! d cur-tok out-accepted 1 w-us)
                         (set! s.cegar-b1-steps (fx+ s.cegar-b1-steps 1))
                         (set! s.total-waves (fx+ s.total-waves 1))
                         (set! s.total-tokens (fx+ s.total-tokens 1))
                         (values 1 0 'cegar-b1)))))
                  ;; Regime 2: Coalesced Multi-Branch Tree `V ∪ J` + Gap `G4` MoE Confinement!
                  (else
                   ;; Gap G5 Canonical Flush strictly BEFORE any `V ∪ J` wave!
                   (pb-session-flush! s)
                   (let-values (((n-acc nanf jn _drops)
                                 (jacobi-metal-exec-wave! d s.v-toks-buf s.v-pars-buf v-n out-accepted 0 v-cap)))
                     (if (or (fx<= n-acc 0) (fx> nanf 0))
                       (values 0 1 'wave-error)
                       (begin
                         (%pb-record-emitted! s cur-tok out-accepted n-acc)
                         ;; Mirror harvested `J` transitions into multi-branch pool for future forks!
                         (when (fx> jn 0)
                           (let* ((st    (jacobi-metal-driver-kv-tree d))
                                  (eff-n (emmu-kv-tree-state-eff-n st))
                                  (eff-vc (fxmax 1 (fx- eff-n jn)))
                                  (etoks (emmu-kv-tree-state-eff-tokens st))
                                  (epars (emmu-kv-tree-state-eff-parents st))
                                  (preds (emmu-kv-tree-state-pred-tokens st)))
                             (do ((j 0 (fx+ j 1))) ((fx>= j jn))
                               (let* ((si (fx+ eff-vc j))
                                      (pi (s32vector-ref epars si)))
                                 (when (fx>= pi 0)
                                   (mb-pool-observe-pair!
                                     s.mb-pool
                                     (s32vector-ref etoks pi)
                                     (s32vector-ref etoks si)
                                     (s32vector-ref preds si)))))))
                         (when (fx> br-cnt 0)
                           (set! s.tree-branch-waves (fx+ s.tree-branch-waves 1)))
                         (when (jacobi-metal-driver-last-wave-ncmp? d)
                           (set! s.tree-branch-wins (fx+ s.tree-branch-wins 1)))
                         (set! s.total-waves (fx+ s.total-waves 1))
                         (set! s.total-tokens (fx+ s.total-tokens n-acc))
                         (values n-acc 0 (if (fx> br-cnt 0) 'tree-branch 'linear-wave)))))))))))))))

(def (pb-session-stats (sess : post-bandwidth-wave-session)) => :list
  (using (s sess :- post-bandwidth-wave-session)
    `((total-waves         . ,s.total-waves)
      (total-tokens        . ,s.total-tokens)
      (tok-per-wave        . ,(fl/ (exact->inexact s.total-tokens)
                                   (exact->inexact (fxmax 1 s.total-waves))))
      (r1-hard-waves       . ,s.r1-hard-waves)
      (r1-forced-tokens    . ,s.r1-forced-tokens)
      (tree-branch-waves   . ,s.tree-branch-waves)
      (tree-branch-wins    . ,s.tree-branch-wins)
      (grammar-tree-nodes  . ,s.grammar-tree-nodes)
      (moe-sparse-b1-steps . ,s.moe-sparse-b1-steps)
      (cegar-b1-steps      . ,s.cegar-b1-steps)
      (g5-tail-flushes     . ,s.g5-tail-flushes)
      (pool                . ,(mb-pool-stats s.mb-pool))
      (jacobi              . ,(jacobi-metal-driver-stats s.jdrv))
      (moe-sparse          . ,(and s.moe-sparse-opt (moe-sparse-driver-stats s.moe-sparse-opt)))
      (cegar               . ,(and s.cegar-opt (cegar-live-stats s.cegar-opt))))))

(.def (PostBandwidthWaveDriver. self [AlgorithmEngineBase.])
  feature-name:        'decode-post-bandwidth-tree-grammar-cegar-moe-driver
  implementation-name: 'unified-r1-forced-multibranch-tree-cegar-sparse-moe-engine
  zero-ulp-exact?:     #t
  create-pool:         create-multi-branch-draft-pool
  build-tree-v!:       jacobi-build-multibranch-tree-v!
  create-session:      create-post-bandwidth-wave-session
  seed-tokens!:        pb-session-seed-tokens!
  attach-grammar!:     pb-session-attach-grammar!
  step!:               pb-session-step!
  flush!:              pb-session-flush!
  stats:               pb-session-stats)
