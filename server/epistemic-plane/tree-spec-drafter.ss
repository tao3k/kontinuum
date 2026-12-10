;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/tree-spec-drafter
;;; Feature:   Zero-Legacy Tree-First Speculation Interfaces (`TreeSpanDrafterIface`,
;;;            `TreeWaveActuatorIface`), 4-Source Multi-Branch Deduplicated Tree
;;;            Drafter (Suffix Trie + Diamond Salvage + Multi-Order Engram Tree +
;;;            Neural ROI), and Pure-Scheme Zero-C Structural Forced-Span Oracle
;;;            (`SpanOracleIface` for `|O(C)| = 1` deterministic grammar segments).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/interface
        :std/sync/atomic
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/ngram-engram
        (only-in :tao3k/kontinuum/runtime/decode/geometric-wave-horizon
                 match-depth->confidence-bp)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/types
                 JacobiLookaheadPlannerIface?
                 JacobiLookaheadPlannerIface-plan-wave!
                 jacobi-wave-plan)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/engine
                 jacobi-lookahead-planner
                 jacobi-lookahead-planner?
                 jacobi-plan-disjoint-wave!)
        (only-in :tao3k/kontinuum/runtime/residency/features/execution-residency/platforms
                 active-execution-platform)
        (only-in :clan/poo/object .@)
        "serving-regime-mop.ss")

(export
  (interface-out TreeSpanDrafterIface)
  (interface-out TreeWaveActuatorIface)
  seed-turn-engram-from-tokens!
  seed-user-turn-high-signal-engram!
  set-drafter-recurrent-mode!
  prime-drafter-ctx-ring!
  drafter-last-confidence-bp
  build-disjoint-jacobi-augmented-tree!
  (struct-out structural-forced-span-oracle)
  make-structural-forced-span-oracle-iface
  make-json-schema-forced-span-oracle-iface)

;; ============================================================================
;; 1. Plane-3 Native `:std/interface` Tree-First Hot Vtables
;; ============================================================================

;; Multi-branch speculative tree drafter: writes topological tree with root
;; `root-tok` at slot 0 (`pars[0] = -1`, `0 <= pars[i] < i`) and returns `n-nodes`
;; (`1 <= n-nodes <= cap`; `n-nodes == 1` signals zero speculation -> direct B=1).
(interface TreeSpanDrafterIface
  (draft-tree! root-tok out-toks-s32 out-pars-s32 cap) => :fixnum)

;; Tree-native coalesced GPU wave actuator: verifies `n-nodes` topological tree
;; in ONE GPU wave (`is_tree = 1` on branching trees or `is_tree = 0` on linear chains)
;; and returns `#(accepted-draft next-tok entropy-cb depth-exited? dram-bytes accepted-s32-or-#f)`.
(interface TreeWaveActuatorIface
  (exec-tree-wave! sync-s32 sync-n toks-s32 pars-s32 n-nodes mcde-ok?) => :vector)

;; ============================================================================
;; 2. Prompt/Conversation Multi-Order Engram Seeding (`n = 1..4`, Fanout = 3)
;; ============================================================================

;; Seed an `engram-table` directly from prompt/history token IDs (zero GPU cost)
;; so multi-branch tree drafting has instant 2..4-gram phrase coverage on Turn 1..N!
;; Conversation history seeds at `base-score = 860`; latest user prompt tail (last 96
;; tokens) seeds at high-signal priority `910` so domain phrases in pure prose turns
;; ("heap allocation", "GC pause", "wave budget") build multi-branch candidate trees!
(def (seed-turn-engram-from-tokens! engram-opt (prompt-tokens : :list) (base-score : :fixnum := 860)) => :fixnum
  (if (or (not (engram-table? engram-opt)) (not (pair? prompt-tokens)))
    0
    (let* ((et  (:- engram-opt engram-table))
           (n   (fxmin 4096 (length prompt-tokens)))
           (vec (make-s32vector n 0)))
      (let fill ((xs prompt-tokens) (i 0))
        (when (and (pair? xs) (fx< i n))
          (s32vector-set! vec i (:- (car xs) :fixnum))
          (fill (cdr xs) (fx+ i 1))))
      (let ((ins (:- (engram-insert-sequence! et vec base-score) :fixnum)))
        ;; Boost the latest user prompt tail (`<= 96` tokens) with high-signal priority `910`
        (when (fx>= n 4)
          (let* ((tlen (fxmin 96 n))
                 (toff (fx- n tlen))
                 (tvec (make-s32vector tlen 0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j tlen))
              (s32vector-set! tvec j (s32vector-ref vec (fx+ toff j))))
            (engram-insert-sequence! et tvec (fxmax 910 (fx+ base-score 50)))))
        ins))))

;; Explicitly insert high-signal phrase/causal-cone token sequences (`score = 920`).
(def (seed-user-turn-high-signal-engram! engram-opt (toks : :list) (score : :fixnum := 920)) => :fixnum
  (if (or (not (engram-table? engram-opt)) (not (pair? toks)))
    0
    (let* ((n   (fxmin 512 (length toks)))
           (vec (make-s32vector n 0)))
      (let lp ((xs toks) (i 0))
        (when (and (pair? xs) (fx< i n))
          (s32vector-set! vec i (:- (car xs) :fixnum))
          (lp (cdr xs) (fx+ i 1))))
      (:- (engram-insert-sequence! (:- engram-opt engram-table) vec score) :fixnum))))

(def +drafter-recurrent-table+ (make-hash-table-eq weak-keys: #t))

(def (set-drafter-recurrent-mode! drafter-iface (recurrent? : :boolean)) => :void
  (when (interface-instance? drafter-iface)
    (let ((raw (interface-instance-object drafter-iface)))
      (when (suffix-automaton-span-drafter? raw)
        (if recurrent?
          (hash-put! +drafter-recurrent-table+ raw #t)
          (hash-remove! +drafter-recurrent-table+ raw)))))
  (void))

;; Prime `suffix-automaton-span-drafter`'s 8-token `ctx-ring` from the tail of
;; `prompt-tokens` (without double-ingesting into `d.sd`) so Wave 0 immediately
;; has full 4-gram engram context!
(def (prime-drafter-ctx-ring! drafter-iface (prompt-tokens : :list)) => :void
  (when (and (interface-instance? drafter-iface) (pair? prompt-tokens))
    (let ((raw (interface-instance-object drafter-iface)))
      (when (suffix-automaton-span-drafter? raw)
        (using (d raw :- suffix-automaton-span-drafter)
          (let* ((len  (length prompt-tokens))
                 (take (fxmin 8 len))
                 (tail (list-tail prompt-tokens (fx- len take))))
            (let lp ((xs tail) (i 0))
              (when (and (pair? xs) (fx< i take))
                (s32vector-set! d.ctx-ring i (:- (car xs) :fixnum))
                (lp (cdr xs) (fx+ i 1))))
            (set! d.ctx-len take))))))
  (void))

;; Returns conservative epistemic structural confidence (bp) from the drafter's
;; latest suffix match context depth and wave mode.
(def (drafter-last-confidence-bp drafter-or-iface (tree-mode? : :boolean := #f)) => :fixnum
  (let ((raw (if (interface-instance? drafter-or-iface)
               (interface-instance-object drafter-or-iface)
               drafter-or-iface)))
    (if (suffix-automaton-span-drafter? raw)
      (using (d raw :- suffix-automaton-span-drafter)
        (match-depth->confidence-bp (suffix-drafter-last-match-len d.sd) tree-mode?))
      (match-depth->confidence-bp 0 tree-mode?))))

;; ============================================================================
;; 3. 4-Source Multi-Branch Deduplicated Speculative Tree Builder
;; ============================================================================

(def (%tree-find-or-add-child! (toks : :s32vector) (pars : :s32vector)
                               (n : :fixnum) (cap : :fixnum)
                               (par : :fixnum) (tok : :fixnum))
  ;; Returns `(values child-idx new-n)`; `-1` if tree is full.
  (let scan ((j (fx+ par 1) :- :fixnum))
    (cond
      ((fx>= j n)
       (if (fx< n cap)
         (begin
           (s32vector-set! toks n tok)
           (s32vector-set! pars n par)
           (values n (fx+ n 1)))
         (values -1 n)))
      ((and (fx= (s32vector-ref pars j) par)
            (fx= (s32vector-ref toks j) tok))
       (values j n))
      (else (scan (fx+ j 1))))))

(def (%tree-graft-linear-branch! (toks : :s32vector) (pars : :s32vector)
                                 (n : :fixnum) (cap : :fixnum)
                                 (src : :s32vector) (src-off : :fixnum) (src-len : :fixnum)) => :fixnum
  (let lp ((i 0 :- :fixnum) (par 0 :- :fixnum) (cur-n n :- :fixnum))
    => :fixnum
    (if (or (fx>= i src-len) (fx>= cur-n cap))
      cur-n
      (let-values (((idx nn) (%tree-find-or-add-child! toks pars cur-n cap par
                                                       (s32vector-ref src (fx+ src-off i)))))
        (if (fx< idx 0)
          cur-n
          (lp (fx+ i 1) idx nn))))))

;; Multi-source hybrid tree builder on `suffix-automaton-span-drafter`:
;;   - Strong linear suffix lock (`hits >= 1`, `miss-streak == 0`, match >= 8):
;;     keeps full wide linear chain (`<= 32` nodes) for peak `200-262 tok/s` AMX verification!
;;   - Bifurcation / prose / multi-branch regime:
;;     constructs a deduplicated multi-branch topological tree fusing:
;;       1. Multi-branch Suffix Trie (`suffix-drafter-propose-tree`, up to 3 matches)
;;       2. Diamond Hot-Suffix Salvage branch
;;       3. Multi-Order Multi-Fanout Engram Tree (`n=4..2`, top-3 fanout + 1-step rollout)
;;       4. Optional ROI-positive Neural Draft branch (`neural-fn`).
(def (%sad-draft-tree! (self : suffix-automaton-span-drafter)
                       (root-tok : :fixnum)
                       (out-toks : :s32vector)
                       (out-pars : :s32vector)
                       (cap : :fixnum)) => :fixnum
  (using (d self :- suffix-automaton-span-drafter)
    (set! d.last-neural? #f)
    (let* ((plat-cap (let ((p (active-execution-platform)))
                       (if p (fxmax 64 (:- (.@ p max-batch) :fixnum)) 256)))
           (lim (fxmin (fxmin cap plat-cap)
                       (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
      (if (fx<= lim 1)
        (begin
          (when (fx>= lim 1)
            (s32vector-set! out-toks 0 root-tok)
            (s32vector-set! out-pars 0 -1))
          (fxmax 0 lim))
        (let* ((max-draft (fxmin (fx- lim 1) d.max-gamma))
               (lin-cap   (cond ((and (fx>= d.hits 2) (fx= d.miss-streak 0)) (fxmin max-draft 31))
                                ((and (fx= d.hits 1) (fx= d.miss-streak 0))  (fxmin max-draft 15))
                                (else 0)))
               ;; Require context depth >= 3 for wide linear chains (>= 4 to unlock B > 16),
               ;; preventing 2-token collisions from launching wasted wide linear overshoot.
               (lin-raw   (if (fx>= lin-cap 8)
                            (:- (suffix-drafter-propose-into! d.sd lin-cap d.last-draft 0 3) :fixnum)
                            0))
               (lin-depth (if (fx> lin-raw 0) (suffix-drafter-last-match-len d.sd) 0))
               (lin-n     (cond
                            ((fx< lin-raw 8) 0)
                            ((and (fx< lin-depth 4) (fx> lin-raw 15)) 15)
                            (else lin-raw))))
          (if (fx>= lin-n 8)
            (begin
              (s32vector-set! out-toks 0 root-tok)
              (s32vector-set! out-pars 0 -1)
              (do ((i 0 (fx+ i 1))) ((fx>= i lin-n))
                (s32vector-set! out-toks (fx+ i 1) (s32vector-ref d.last-draft i))
                (s32vector-set! out-pars (fx+ i 1) i))
              (set! d.last-dn (fxmin lin-n (s32vector-length d.last-draft)))
              (fx+ lin-n 1))
            ;; Multi-branch Tree-First path:
            ;;   - Recurrent GDN (`openjev-4b`): exact `<= 8`-node Zero-Blit Tree-WY GDN
            ;;     ceiling (zero truncation, full primary branch depth inside `[0..7]`)!
            ;;   - Pure-attention (`Gemma-4`): extends up to `16`-node `EmmuKvBranchingTree.`!
            (let* ((rec?     (and (hash-get +drafter-recurrent-table+ d) #t))
                   (tree-cap (fxmin lim (fxmin (fx+ max-draft 1)
                                               (if rec? 8 (if (fx= d.hits 0) 8 16)))))
                   (min-n    (cond ((fx>= d.miss-streak 2) 4)
                                   ((fx= d.miss-streak 1)  3)
                                   ((fx= d.hits 0)         3)
                                   (else                   2)))
                   ;; 1. Multi-Branch Suffix Trie (up to 3 historical continuations)
                   (n1       (:- (suffix-drafter-propose-tree
                                   d.sd root-tok tree-cap 3 out-toks out-pars min-n)
                                 :fixnum))
                   ;; 2. Diamond Hot-Suffix Salvage branch under root 0
                   (n2       (let ((slen d.salvage-len))
                               (if (or (fx< slen 2) (fx>= n1 tree-cap))
                                 n1
                                 (let* ((svec d.salvage-vec)
                                        (slim (fxmin 3 (fx- slen 1))))
                                   (let scan ((k 0 :- :fixnum)) => :fixnum
                                     (cond
                                       ((fx>= k slim) n1)
                                       ((fx= (s32vector-ref svec k) root-tok)
                                        (let ((nn (%tree-graft-linear-branch!
                                                    out-toks out-pars n1 tree-cap
                                                    svec (fx+ k 1) (fx- slen (fx+ k 1)))))
                                          (set! d.salvage-len 0)
                                          nn))
                                       (else (scan (fx+ k 1)))))))))
                   ;; 3. Multi-Order Multi-Fanout Engram Tree:
                   ;;    - On active bifurcation (`n2 > 1`): graft up to 3 siblings (`sc >= 810`) + rollout
                   ;;    - On pure prose (`n2 == 1`):
                   ;;      * Pure-attention AMX: full multi-fanout context prose tree (`<= 5` nodes, `sc >= 900`)
                   ;;      * Recurrent GDN: zero-regret `B=2` single-probe guard (`ctx >= 3`, `streak == 0`, `sc >= 910`)
                   (n3       (if (or (not (engram-table? d.engram-opt))
                                     (fx>= n2 tree-cap)
                                     (fx< d.ctx-len 2)
                                     (and rec? (fx= n2 1) (or (fx< d.ctx-len 3) (fx> d.miss-streak 0))))
                               n2
                               (let* ((et     (:- d.engram-opt engram-table))
                                      (cold?  (fx= n2 1))
                                      (cap-3  (cond ((not cold?) tree-cap)
                                                    (rec? (fxmin tree-cap 2))
                                                    ((fx< d.miss-streak 2) (fxmin tree-cap 5))
                                                    (else (fxmin tree-cap 2))))
                                      (req-k  (if (and cold? (or rec? (fx>= d.miss-streak 2))) 1 3))
                                      (nf     (:- (engram-query-into!
                                                    et d.ctx-ring d.ctx-len
                                                    d.eng-toks d.eng-scores req-k)
                                                  :fixnum))
                                      (thr    (cond ((not cold?) 810)
                                                    (rec? 910)
                                                    ((fx< d.miss-streak 2) 900)
                                                    (else 915))))
                                 (let lp ((i 0 :- :fixnum) (cn n2 :- :fixnum)) => :fixnum
                                   (if (or (fx>= i nf) (fx>= cn cap-3))
                                     cn
                                     (let ((tk (u32vector-ref d.eng-toks i))
                                           (sc (u16vector-ref d.eng-scores i)))
                                       (if (fx< sc thr)
                                         (lp (fx+ i 1) cn)
                                         (let-values (((cidx nn)
                                                       (%tree-find-or-add-child!
                                                         out-toks out-pars cn cap-3 0 tk)))
                                           (if (or (fx< cidx 0) (fx>= nn cap-3))
                                             (lp (fx+ i 1) nn)
                                             ;; 1-step greedy engram extension under child `cidx`
                                             (let* ((tmp (make-s32vector 4 0))
                                                    (c0  (fxmin 3 d.ctx-len))
                                                    (off (fx- d.ctx-len c0)))
                                               (do ((j 0 (fx+ j 1))) ((fx>= j c0))
                                                 (s32vector-set! tmp j (s32vector-ref d.ctx-ring (fx+ off j))))
                                               (s32vector-set! tmp c0 tk)
                                               (let ((et2 (make-u32vector 1 0))
                                                     (es2 (make-u16vector 1 0)))
                                                 (let ((nf2 (:- (engram-query-into! et tmp (fx+ c0 1) et2 es2 1) :fixnum)))
                                                   (if (and (fx> nf2 0) (fx>= (u16vector-ref es2 0) (if cold? 880 850)))
                                                     (let-values (((_g nn2)
                                                                   (%tree-find-or-add-child!
                                                                     out-toks out-pars nn cap-3 cidx
                                                                     (u32vector-ref et2 0))))
                                                       (lp (fx+ i 1) nn2))
                                                     (lp (fx+ i 1) nn))))))))))))))
                   ;; 4. Pluggable Neural Draft Branch (when ROI gate permits and tree still empty/open)
                   (n4       (if (or (not (procedure? d.neural-fn))
                                     (fx< d.neural-mode 0)
                                     (fx> n3 2)
                                     (fx>= n3 tree-cap))
                               n3
                               (let* ((t0   (time->seconds (current-time)))
                                      (toks (with-catch (lambda (_e) '())
                                              (lambda () (d.neural-fn root-tok (fxmin 4 (fx- tree-cap n3))))))
                                      (dtus (inexact->exact (round (* (- (time->seconds (current-time)) t0) 1000000.0)))))
                                 (if (not (pair? toks))
                                   n3
                                   (let ((tmp (make-s32vector (length toks) 0)))
                                     (let cp ((xs toks) (i 0))
                                       (when (pair? xs)
                                         (s32vector-set! tmp i (:- (car xs) :fixnum))
                                         (cp (cdr xs) (fx+ i 1))))
                                     (set! d.last-neural? #t)
                                     (set! d.last-neural-us (fxmax 0 dtus))
                                     (%tree-graft-linear-branch! out-toks out-pars n3 tree-cap tmp 0 (s32vector-length tmp))))))))
              ;; Record primary branch into `last-draft` for Diamond Salvage if partially rejected
              (let ((rec-n (fxmin (fxmax 0 (fx- n4 1)) (s32vector-length d.last-draft))))
                (do ((i 0 (fx+ i 1))) ((fx>= i rec-n))
                  (s32vector-set! d.last-draft i (s32vector-ref out-toks (fx+ i 1))))
                (set! d.last-dn rec-n))
              n4)))))))

(implement TreeSpanDrafterIface suffix-automaton-span-drafter
  (draft-tree! %sad-draft-tree!))

;; ============================================================================
;; 4. Pure-Scheme Zero-C Structural Forced-Span Byte-DFA Oracle (`SpanOracleIface`)
;; ============================================================================
;; Materializes `|O(C)| = 1` deterministic grammar tokens (`r1-forced-tokens > 0`,
;; `0 B` GPU weight DRAM during decode + lazy coalesced `gpu-prog-sync-forced-span!`)
;; for constrained JSON / Tool-Call / literal-skeleton turns WITHOUT any C `cdfa`!

(defstruct structural-forced-span-oracle
  ((segments   : :vector)   ;; vector of `(cons 'forced s32vector)` | `(cons 'closed s32vector)` | `(cons 'free stop-toks-list)`
   (seg-idx    : :fixnum)
   (tok-off    : :fixnum)
   (forced-cnt : :t))       ;; atomic-fxbox
  final: #t)

(def (%sfs-probe-forced! (self : structural-forced-span-oracle) _cur-tok
                         (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- structural-forced-span-oracle)
    (let ((nseg (vector-length o.segments))
          (lim  (fxmin cap (s32vector-length out-s32))))
      (if (or (fx>= o.seg-idx nseg) (fx<= lim 0))
        0
        (let ((seg (vector-ref o.segments o.seg-idx)))
          (if (not (and (pair? seg) (eq? (car seg) 'forced)))
            0
            (let* ((vec  (:- (cdr seg) :s32vector))
                   (vlen (s32vector-length vec))
                   (rem  (fx- vlen o.tok-off))
                   (take (fxmin lim rem)))
              (if (fx<= take 0)
                (begin
                  (set! o.seg-idx (fx+ o.seg-idx 1))
                  (set! o.tok-off 0)
                  0)
                (begin
                  (do ((i 0 (fx+ i 1))) ((fx>= i take))
                    (s32vector-set! out-s32 i (s32vector-ref vec (fx+ o.tok-off i))))
                  (set! o.tok-off (fx+ o.tok-off take))
                  (when (fx>= o.tok-off vlen)
                    (set! o.seg-idx (fx+ o.seg-idx 1))
                    (set! o.tok-off 0))
                  (atomic-fxbox-fetch-add! o.forced-cnt take (memory-order relaxed))
                  take)))))))))

(def (%sfs-probe-closed! (self : structural-forced-span-oracle) _cur-tok
                         (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- structural-forced-span-oracle)
    (let ((nseg (vector-length o.segments))
          (lim  (fxmin 16 (fxmin cap (s32vector-length out-s32)))))
      (if (or (fx>= o.seg-idx nseg) (fx<= lim 0))
        0
        (let ((seg (vector-ref o.segments o.seg-idx)))
          (if (not (and (pair? seg) (eq? (car seg) 'closed)))
            0
            (let* ((vec (:- (cdr seg) :s32vector))
                   (n   (fxmin lim (s32vector-length vec))))
              (if (and (fx>= n 2) (fx<= n 16))
                (begin
                  (do ((i 0 (fx+ i 1))) ((fx>= i n))
                    (s32vector-set! out-s32 i (s32vector-ref vec i)))
                  n)
                0))))))))

(def (%sfs-advance! (self : structural-forced-span-oracle) (tok-id : :fixnum)) => :void
  (using (o self :- structural-forced-span-oracle)
    (when (fx< o.seg-idx (vector-length o.segments))
      (let ((seg (vector-ref o.segments o.seg-idx)))
        (cond
          ((and (pair? seg) (eq? (car seg) 'closed))
           (set! o.seg-idx (fx+ o.seg-idx 1))
           (set! o.tok-off 0))
          ((and (pair? seg) (eq? (car seg) 'free))
           (let ((stops (cdr seg)))
             (when (and (list? stops) (memv tok-id stops))
               (set! o.seg-idx (fx+ o.seg-idx 1))
               (set! o.tok-off 0))))))))
  (void))

(def (%sfs-reset! (self : structural-forced-span-oracle)) => :void
  (set! (structural-forced-span-oracle-seg-idx self) 0)
  (set! (structural-forced-span-oracle-tok-off self) 0)
  (void))

(implement SpanOracleIface structural-forced-span-oracle
  (probe-forced-span! %sfs-probe-forced!)
  (probe-closed-set!  %sfs-probe-closed!)
  (advance-token!     %sfs-advance!)
  (reset-oracle!      %sfs-reset!))

(def (make-structural-forced-span-oracle-iface (segments : :vector))
  (let ((raw (make-structural-forced-span-oracle segments 0 0 (make-atomic-fxbox 0))))
    (values (SpanOracleIface raw) raw)))

;; Compile a JSON-object required-keys skeleton `(key1 key2 ...)` using `encode-text-fn`
;; into a live pure-Scheme `SpanOracleIface` whose deterministic punctuation/key spans
;; (`{"key1": `, `, "key2": `, `}`) materialize at 0 B GPU weight DRAM (`|O(C)| = 1`)!
(def (make-json-schema-forced-span-oracle-iface (keys : :list) (encode-text-fn : :procedure)
                                                (quote-toks : :list := '()))
  (let ((enc->s32 (lambda (s)
                    (let* ((xs (encode-text-fn s))
                           (n  (length xs))
                           (v  (make-s32vector n 0)))
                      (let lp ((r xs) (i 0))
                        (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
                      v))))
    (let lp ((ks keys) (first? #t) (acc '()))
      (if (null? ks)
        (let* ((segs (list->vector (reverse (cons (cons 'forced (enc->s32 "}")) acc)))))
          (make-structural-forced-span-oracle-iface segs))
        (let* ((k    (:- (car ks) :string))
               (pre  (if first? (string-append "{\"" k "\": ") (string-append ", \"" k "\": ")))
               (acc1 (cons (cons 'free quote-toks) (cons (cons 'forced (enc->s32 pre)) acc))))
          (lp (cdr ks) #f acc1))))))

;; Thin leaf adapter coupling `TreeSpanDrafterIface` (committable verification
;; sub-tree `V`) with runtime feature `(decode +jacobi-lookahead)` (strictly
;; `non_committable` parallel Jacobi lookahead sub-tree `J` within hardware
;; zero-blit capacity).
(def (build-disjoint-jacobi-augmented-tree!
       drafter-iface
       planner-or-iface
       (root-tok : :fixnum)
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (cap : :fixnum)
       (recurrent-gdn? : :boolean := #f))
  => jacobi-wave-plan
  (let* ((hw-cap   (if recurrent-gdn? (fxmin cap 8) (fxmin cap 16)))
         (v-cap    (fxmax 1 hw-cap))
         (v-n      (cond
                     ((TreeSpanDrafterIface? drafter-iface)
                      (fxmax 1 (:- (TreeSpanDrafterIface-draft-tree!
                                     drafter-iface root-tok out-toks out-pars v-cap)
                                   :fixnum)))
                     ((and (interface-instance? drafter-iface)
                           (suffix-automaton-span-drafter? (interface-instance-object drafter-iface)))
                      (fxmax 1 (%sad-draft-tree!
                                 (:- (interface-instance-object drafter-iface)
                                     suffix-automaton-span-drafter)
                                 root-tok out-toks out-pars v-cap)))
                     ((suffix-automaton-span-drafter? drafter-iface)
                      (fxmax 1 (%sad-draft-tree!
                                 (:- drafter-iface suffix-automaton-span-drafter)
                                 root-tok out-toks out-pars v-cap)))
                     (else
                      (s32vector-set! out-toks 0 root-tok)
                      (s32vector-set! out-pars 0 -1)
                      1))))
    (cond
      ((JacobiLookaheadPlannerIface? planner-or-iface)
       (:- (JacobiLookaheadPlannerIface-plan-wave!
             planner-or-iface out-toks out-pars v-n hw-cap recurrent-gdn?)
           jacobi-wave-plan))
      ((jacobi-lookahead-planner? planner-or-iface)
       (jacobi-plan-disjoint-wave!
         (:- planner-or-iface jacobi-lookahead-planner)
         out-toks out-pars v-n hw-cap recurrent-gdn?))
      (else
       (error "build-disjoint-jacobi-augmented-tree!: invalid planner" planner-or-iface)))))
