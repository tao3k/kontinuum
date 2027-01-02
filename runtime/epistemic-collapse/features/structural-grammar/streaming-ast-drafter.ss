;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter
;;; Feature:   Zero-GPU Multi-Scope Incremental Streaming Code-AST & Spine-Tip
;;;            Continuation Drafter (`SG-3` + `CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean`).
;;;
;;; Tracks:
;;;   - Live code fences (````scheme / ```json / ```python / ```rust / ...```) AND
;;;     unfenced code contexts (`import `, `from `, `def `, `class `, `async `, `(def `, `fn `, `struct `)
;;;   - Cross-phase `<think>` -> Answer symbol/continuation transfer (`think-table`)
;;;   - Incremental delimiter stacks (`(`, `[`, `{`, `"`) & Python/code block indentation
;;;   - Multi-order in-scope AST continuations (`2048` entries, up to `12`-token chains)
;;;   - Arbitrary `(prev-tok, tip-tok)` spine-tip queries for zero-GPU DFlash spine extension!
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/`, ZERO mutexes, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.))

(export
  streaming-ast-draft-admissible?
  streaming-ast-grafted-total-nodes
  ast-cross-phase-spine-tip-admissible?
  (struct-out streaming-ast-drafter)
  create-streaming-ast-drafter
  streaming-ast-drafter-reset!
  streaming-ast-drafter-begin-turn!
  streaming-ast-drafter-seed-prompt!
  streaming-ast-drafter-in-code?
  streaming-ast-drafter-delim-depth
  streaming-ast-drafter-observe-token!
  streaming-ast-drafter-propose!
  streaming-ast-drafter-propose-rich!
  streaming-ast-drafter-propose-from-pair!
  streaming-ast-drafter-stats
  StreamingAstDrafter.)

;; ============================================================================
;; 1. Exact Lean-Bound `SG-3` Admission & Bounded-Graft Predicates
;; ============================================================================

(def (streaming-ast-draft-admissible?
       (in-code? : :boolean) (cand-len : :fixnum) (df-cap : :fixnum)) => :boolean
  (and in-code? (fx>= cand-len 2) (fx>= df-cap 2)))

(def (streaming-ast-grafted-total-nodes
       (df-nodes : :fixnum) (ast-cand-len : :fixnum) (df-cap : :fixnum)) => :fixnum
  (fxmin df-cap (fx+ df-nodes (if (fx> ast-cand-len 0) (fx- ast-cand-len 1) 0))))

;; Cross-phase linear spine-tip extension guard (`PreemptibleQuiescentAndAdaptiveGrammarLaw.lean`):
;; permits `>= 2`-token pair continuations from prompt/think/code tables strictly on linear
;; spines (`branches = 0`, `gdn-ro = 1`) bounded by `budget >= 2`.
(def (ast-cross-phase-spine-tip-admissible?
       (prev-tok : :fixnum) (tip-tok : :fixnum) (chain-len : :fixnum) (budget : :fixnum)) => :boolean
  (and (fx>= prev-tok 0) (fx>= tip-tok 0) (fx>= chain-len 2) (fx>= budget 2)))

;; ============================================================================
;; 2. Multi-Scope Incremental Code-AST, Indentation & Delimiter-Stack Drafter
;; ============================================================================

(def +ast-max-entries+ 2048)
(def +ast-max-chain+   12)
(def +ast-ring-cap+    16)

(defstruct streaming-ast-drafter
  ((in-fence?      : :boolean)
   (direct-code?   : :boolean)
   (in-string?     : :boolean)
   (str-escape?    : :boolean)
   (backtick-run   : :fixnum)
   (delim-stack    : :list)       ;; stack of expected closing chars (#\) #\] #\})
   (tok-ring       : :s32vector)  ;; rolling window of last 16 observed token IDs
   (ring-len       : :fixnum)
   (prev-tok       : :fixnum)
   (cont-table     : :t)          ;; hash-table-eqv: live code `(pair-key -> s32vector)`
   (think-table    : :t)          ;; hash-table-eqv: cross-phase `<think>`/prose `(pair-key -> s32vector)`
   (sym-table      : :t)          ;; hash-table-eqv: 1-token code/think symbol `(tok -> s32vector)`
   (close-tok-tbl  : :t)          ;; hash-table-eqv: `(char-int -> fixnum)` observed close tokens
   (after-nl?      : :boolean)
   (last-line-col? : :boolean)
   (indent-tok     : :fixnum)     ;; most recent leading indentation token observed after `\n` in code
   (obs-tokens     : :fixnum)
   (proposals      : :fixnum)
   (hits           : :fixnum)
   (spine-exts     : :fixnum)
   (indent-hits    : :fixnum)
   (multihop-exts  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#streaming-ast-drafter)

(def (create-streaming-ast-drafter) => streaming-ast-drafter
  (make-streaming-ast-drafter
    #f #f #f #f 0 '()
    (make-s32vector +ast-ring-cap+ -1) 0 -1
    (make-hash-table-eqv)
    (make-hash-table-eqv)
    (make-hash-table-eqv)
    (make-hash-table-eqv)
    #f #f -1
    0 0 0 0 0 0))

(def (streaming-ast-drafter-reset! (d : streaming-ast-drafter)) => :void
  (using (s d :- streaming-ast-drafter)
    (set! s.in-fence? #f)
    (set! s.direct-code? #f)
    (set! s.in-string? #f)
    (set! s.str-escape? #f)
    (set! s.backtick-run 0)
    (set! s.delim-stack '())
    (set! s.ring-len 0)
    (set! s.prev-tok -1)
    (hash-clear! s.cont-table)
    (hash-clear! s.think-table)
    (hash-clear! s.sym-table)
    (hash-clear! s.close-tok-tbl)
    (set! s.after-nl? #f)
    (set! s.last-line-col? #f)
    (set! s.indent-tok -1)
    (set! s.obs-tokens 0))
  (void))

;; Cross-turn boundary reset (`PersistentAstAndGraftOnlyTraceJitLaw.lean` Section 2):
;; clears transient lexical parser state (`in-fence?`, `direct-code?`, `delim-stack`, `tok-ring`)
;; so an unclosed fence or delimiter never leaks across turns, while preserving bounded
;; learned symbol/continuation tables (`cont-table`, `think-table`, `sym-table`).
(def (streaming-ast-drafter-begin-turn! (d : streaming-ast-drafter)) => :void
  (using (s d :- streaming-ast-drafter)
    (set! s.in-fence? #f)
    (set! s.direct-code? #f)
    (set! s.in-string? #f)
    (set! s.str-escape? #f)
    (set! s.backtick-run 0)
    (set! s.delim-stack '())
    (set! s.ring-len 0)
    (set! s.prev-tok -1)
    (set! s.after-nl? #f)
    (set! s.last-line-col? #f)
    (set! s.indent-tok -1))
  (void))

;; Bounded prompt-token seeding (`PreemptibleQuiescentAndAdaptiveGrammarLaw.lean`):
;; indexes up to `min(max-toks, 256)` trailing prompt tokens into `think-table` and
;; `sym-table` for zero-GPU spine-tip continuations across code and open JSON spans,
;; then resets transient lexical ring/fence/delimiter state so turn entry starts clean.
(def (streaming-ast-drafter-seed-prompt!
       (d : streaming-ast-drafter) (toks : :list) (max-toks : :fixnum := 256)) => :fixnum
  (using (s d :- streaming-ast-drafter)
    (let* ((cap   (fxmax 0 (fxmin max-toks 256)))
           (n     (length toks))
           (dropn (fxmax 0 (fx- n cap)))
           (tail  (let dlp ((xs toks) (k dropn))
                    (if (or (fx<= k 0) (null? xs)) xs (dlp (cdr xs) (fx- k 1)))))
           (seeded 0))
      (set! s.ring-len 0)
      (set! s.prev-tok -1)
      (let lp ((xs tail))
        (when (pair? xs)
          (let ((tid (car xs)))
            (when (and (fixnum? tid) (fx>= tid 0))
              (%ast-record-into-table! s.think-table s.tok-ring s.ring-len tid)
              (%ast-record-sym-chain! s.sym-table s.tok-ring s.ring-len tid)
              (%ast-push-ring! s tid)
              (set! seeded (fx+ seeded 1))))
          (lp (cdr xs))))
      ;; Preserve strict turn lexical isolation (`in-fence? = #f`, `direct-code? = #f`, `delim-stack = '()`).
      (set! s.ring-len 0)
      (set! s.prev-tok -1)
      seeded)))

(def (streaming-ast-drafter-in-code? (d : streaming-ast-drafter)) => :boolean
  (using (s d :- streaming-ast-drafter)
    (or s.in-fence? s.direct-code?)))

(def (streaming-ast-drafter-delim-depth (d : streaming-ast-drafter)) => :fixnum
  (length (streaming-ast-drafter-delim-stack d)))

(def (%ast-pair-key (p : :fixnum) (c : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (fxand p #x1FFFFF) 21) (fxand c #x1FFFFF)))

(def (%ast-record-close-tok! (tbl : :t) (ch : :char) (tid : :fixnum)) => :void
  (let ((k (char->integer ch)))
    (unless (hash-get tbl k)
      (hash-put! tbl k tid)))
  (void))

(def (%ast-record-into-table! (tbl : :t) (ring : :s32vector) (rlen : :fixnum) (tid : :fixnum)) => :void
  (when (and (fx>= rlen 2) (fx< (hash-length tbl) +ast-max-entries+))
    (let* ((a2  (s32vector-ref ring (fx- rlen 2)))
           (a1  (s32vector-ref ring (fx- rlen 1)))
           (pk  (%ast-pair-key a2 a1))
           (old (hash-get tbl pk)))
      (if (s32vector? old)
        (when (not (fx= (s32vector-ref old 0) tid))
          (hash-put! tbl pk (make-s32vector 1 tid)))
        (hash-put! tbl pk (make-s32vector 1 tid)))))
  (when (fx>= rlen 3)
    (let ((k-idx (fxmax 0 (fx- rlen (fx+ +ast-max-chain+ 1)))))
      (let lp ((j k-idx))
        (when (fx<= (fx+ j 2) rlen)
          (let* ((a2  (s32vector-ref ring j))
                 (a1  (s32vector-ref ring (fx+ j 1)))
                 (pk  (%ast-pair-key a2 a1))
                 (rem (fx- rlen (fx+ j 2)))
                 (len (fxmin +ast-max-chain+ (fx+ rem 1))))
            (when (and (fx>= len 2)
                       (or (hash-key? tbl pk) (fx< (hash-length tbl) +ast-max-entries+)))
              (let ((nv (make-s32vector len 0)))
                (do ((m 0 (fx+ m 1))) ((fx>= m rem))
                  (s32vector-set! nv m (s32vector-ref ring (fx+ j (fx+ 2 m)))))
                (s32vector-set! nv rem tid)
                (hash-put! tbl pk nv))))
          (lp (fx+ j 1))))))
  (void))

(def (%ast-push-ring! (s : streaming-ast-drafter) (tid : :fixnum)) => :void
  (let ((rlen s.ring-len)
        (ring s.tok-ring))
    (if (fx< rlen +ast-ring-cap+)
      (begin
        (s32vector-set! ring rlen tid)
        (set! s.ring-len (fx+ rlen 1)))
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i (fx- +ast-ring-cap+ 1)))
          (s32vector-set! ring i (s32vector-ref ring (fx+ i 1))))
        (s32vector-set! ring (fx- +ast-ring-cap+ 1) tid)))
    (set! s.prev-tok tid))
  (void))

(def (%piece-all-spaces? (piece : :string)) => :boolean
  (let ((n (string-length piece)))
    (and (fx>= n 2)
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((char=? (string-ref piece i) #\space) (lp (fx+ i 1)))
                 (else #f))))))

(def (%piece-starts-unfenced-code? (piece : :string)) => :boolean
  (let ((n (string-length piece)))
    (and (fx>= n 2)
         (or (string=? piece "import") (string=? piece "from")
             (string=? piece "def") (string=? piece "class")
             (string=? piece "async") (string=? piece "struct")
             (string=? piece "fn ") (string=? piece "(def")
             (string=? piece "(define") (string=? piece "define")
             (string=? piece "(let") (string=? piece "(lambda")
             (string=? piece "(cond") (string=? piece "{\"")))))

(def (%ast-scan-piece! (s : streaming-ast-drafter) (tid : :fixnum) (piece : :string)) => :void
  (let ((n (string-length piece))
        (only-close-ch #f))
    (when (and (fx= n 1)
               (let ((c0 (string-ref piece 0)))
                 (or (char=? c0 #\)) (char=? c0 #\]) (char=? c0 #\}))))
      (set! only-close-ch (string-ref piece 0)))
    ;; Detect unfenced code blocks (e.g., raw Python `import asyncio`, `def `, `class `)
    (when (and (not s.in-fence?) (not s.direct-code?)
               (or (fx<= s.obs-tokens 4) s.after-nl?)
               (%piece-starts-unfenced-code? piece))
      (set! s.direct-code? #t))
    ;; Capture Python/indented block indentation token immediately after `\n` inside code.
    (when (and (or s.in-fence? s.direct-code?) s.after-nl? (%piece-all-spaces? piece))
      (set! s.indent-tok tid))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((c (string-ref piece i)))
          (cond
            ((char=? c #\`)
             (let ((run (fx+ s.backtick-run 1)))
               (if (fx>= run 3)
                 (begin
                   (set! s.backtick-run 0)
                   (set! s.in-fence? (not s.in-fence?))
                   (unless s.in-fence?
                     (set! s.in-string? #f)
                     (set! s.str-escape? #f)
                     (set! s.delim-stack '())))
                 (set! s.backtick-run run))))
            (else
             (set! s.backtick-run 0)
             (when (and (not s.in-fence?) (not s.direct-code?)
                        (fx<= s.obs-tokens 4)
                        (or (char=? c #\() (char=? c #\{) (char=? c #\[)))
               (set! s.direct-code? #t))
             (cond
               ((char=? c #\newline)
                (set! s.after-nl? #t))
               ((not (char=? c #\space))
                (set! s.after-nl? #f)
                (set! s.last-line-col? (char=? c #\:))))
             (when (or s.in-fence? s.direct-code?)
               (cond
                 (s.in-string?
                  (cond
                    (s.str-escape? (set! s.str-escape? #f))
                    ((char=? c #\\) (set! s.str-escape? #t))
                    ((char=? c #\") (set! s.in-string? #f))))
                 ((char=? c #\") (set! s.in-string? #t))
                 ((char=? c #\() (set! s.delim-stack (cons #\) s.delim-stack)))
                 ((char=? c #\[) (set! s.delim-stack (cons #\] s.delim-stack)))
                 ((char=? c #\{) (set! s.delim-stack (cons #\} s.delim-stack)))
                 ((or (char=? c #\)) (char=? c #\]) (char=? c #\}))
                  (when (and (pair? s.delim-stack) (char=? (car s.delim-stack) c))
                    (set! s.delim-stack (cdr s.delim-stack)))))))))
        (lp (fx+ i 1))))
    (when (and only-close-ch (or s.in-fence? s.direct-code?))
      (%ast-record-close-tok! s.close-tok-tbl only-close-ch tid)))
  (void))

(def (%ast-record-sym-chain! (tbl : :t) (ring : :s32vector) (rlen : :fixnum) (tid : :fixnum)) => :void
  ;; Record 1-token symbol chains up to 6 tokens anchored at recent code/plan identifiers.
  (when (fx>= rlen 1)
    (let ((start (fxmax 0 (fx- rlen 6))))
      (let lp ((j start))
        (when (fx< j rlen)
          (let* ((a0  (s32vector-ref ring j))
                 (rem (fx- rlen (fx+ j 1)))
                 (len (fxmin 6 (fx+ rem 1))))
            (when (and (fx>= len 2)
                       (or (hash-key? tbl a0) (fx< (hash-length tbl) +ast-max-entries+)))
              (let ((nv (make-s32vector len 0)))
                (do ((m 0 (fx+ m 1))) ((fx>= m rem))
                  (s32vector-set! nv m (s32vector-ref ring (fx+ j (fx+ 1 m)))))
                (s32vector-set! nv rem tid)
                (hash-put! tbl a0 nv))))
          (lp (fx+ j 1))))))
  (void))

;; Cycle-free multi-hop continuation collector bounded strictly by `budget`
;; (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean` Section 3).
(def (%ast-collect-multihop (s : streaming-ast-drafter)
                            (p0 : :fixnum) (c0 : :fixnum)
                            (budget : :fixnum) (in-code? : :boolean)
                            (allow-think2? : :boolean := #f))
  (if (or (fx< budget 2) (fx< c0 0))
    (values #f 0 #f)
    (let* ((out    (make-s32vector budget 0))
           (seen   (make-hash-table-eqv))
           (exact? #f))
      (let lp ((p p0) (c c0) (filled 0))
        (if (fx>= filled budget)
          (if (fx>= filled 2) (values out filled exact?) (values #f 0 #f))
          (let* ((pk    (and (fx>= p 0) (%ast-pair-key p c)))
                 (c1    (and pk (hash-get s.cont-table pk)))
                 (c2    (and pk (not (s32vector? c1)) (hash-get s.think-table pk)))
                 (c3    (and in-code? (not (s32vector? c1)) (not (s32vector? c2))
                             (hash-get s.sym-table c)))
                 (min-t (if allow-think2? 2 3))
                 (chain (cond
                          ((s32vector? c1) (set! exact? #t) c1)
                          ((and in-code? (s32vector? c2)) (set! exact? #t) c2)
                          ((and (s32vector? c2) (fx>= (s32vector-length (:- c2 :s32vector)) min-t)) c2)
                          ((s32vector? c3) c3)
                          (else #f))))
            (if (not (s32vector? chain))
              (if (fx>= filled 2) (values out filled exact?) (values #f 0 #f))
              (let* ((cv   (:- chain :s32vector))
                     (clen (s32vector-length cv))
                     (take (fxmin clen (fx- budget filled)))
                     (hkey (or pk (fxior #x40000000 (fxand c #x1FFFFF)))))
                (if (or (fx<= take 0) (hash-key? seen hkey))
                  (if (fx>= filled 2) (values out filled exact?) (values #f 0 #f))
                  (begin
                    (hash-put! seen hkey #t)
                    (do ((i 0 (fx+ i 1))) ((fx>= i take))
                      (s32vector-set! out (fx+ filled i) (s32vector-ref cv i)))
                    (let* ((nf  (fx+ filled take))
                           (np  (if (fx>= take 2)
                                  (s32vector-ref cv (fx- take 2))
                                  c))
                           (nc  (s32vector-ref cv (fx- take 1))))
                      (when (fx> filled 0)
                        (set! s.multihop-exts (fx+ s.multihop-exts 1)))
                      (lp np nc nf))))))))))))

(def (streaming-ast-drafter-observe-token! (d : streaming-ast-drafter)
                                           (tid : :fixnum)
                                           (piece : :string)) => :void
  (using (s d :- streaming-ast-drafter)
    (set! s.obs-tokens (fx+ s.obs-tokens 1))
    (%ast-scan-piece! s tid piece)
    ;; Record continuations in live code table when inside code, AND in cross-phase
    ;; `think-table` + `sym-table` so identifiers/signatures planned during `<think>`
    ;; transfer immediately when Answer enters code!
    (if (or s.in-fence? s.direct-code?)
      (begin
        (%ast-record-into-table! s.cont-table s.tok-ring s.ring-len tid)
        (%ast-record-sym-chain! s.sym-table s.tok-ring s.ring-len tid))
      (begin
        (%ast-record-into-table! s.think-table s.tok-ring s.ring-len tid)
        (when (and (fx>= (string-length piece) 2)
                   (let ((c0 (string-ref piece 0)))
                     (or (char=? c0 #\_) (char=? c0 #\.) (char=? c0 #\:) (char=? c0 #\()
                         (and (char>=? c0 #\A) (char<=? c0 #\Z))
                         (and (char>=? c0 #\a) (char<=? c0 #\z)))))
          (%ast-record-sym-chain! s.sym-table s.tok-ring s.ring-len tid))))
    (%ast-push-ring! s tid))
  (void))

;; Query a cycle-free multi-hop continuation chain strictly anchored at arbitrary `(prev-tok, tip-tok)`
;; (for zero-GPU DFlash spine-tip tail-extension!).
;; Returns `(values ext-toks-s32 ext-len match-len in-code?)` or `(values #f 0 0 in-code?)`.
(def (streaming-ast-drafter-propose-from-pair! (d : streaming-ast-drafter)
                                               (prev-tok : :fixnum)
                                               (tip-tok : :fixnum)
                                               (max-add : :fixnum))
  (using (s d :- streaming-ast-drafter)
    (let* ((in-code? (or s.in-fence? s.direct-code?))
           (bud      (if in-code?
                       (dec.ast-multihop-chain-budget +ast-max-chain+ max-add #t)
                       (fxmin +ast-max-chain+ max-add))))
      (if (or (fx< prev-tok 0) (fx< tip-tok 0) (fx< bud 2))
        (values #f 0 0 in-code?)
        (let-values (((ov olen _ex?) (%ast-collect-multihop s prev-tok tip-tok bud in-code? #t)))
          (if (and (s32vector? ov) (ast-cross-phase-spine-tip-admissible? prev-tok tip-tok olen bud))
            (let ((out (make-s32vector olen 0)))
              (do ((i 0 (fx+ i 1))) ((fx>= i olen))
                (s32vector-set! out i (s32vector-ref ov i)))
              (set! s.spine-exts (fx+ s.spine-exts 1))
              (values out olen (fx+ 2 olen) in-code?))
            (values #f 0 0 in-code?)))))))

;; Rich proposal returning `(values toks-s32 pars-s32 len match-len in-code? symbol-exact? delim-depth)`
;; for pure Tier-1 `Std.Decoding` AST / Symbol-Tree arbitration & cross-drafter extension laws
;; (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` + `Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean`).
(def (streaming-ast-drafter-propose-rich! (d : streaming-ast-drafter)
                                          (cur-tok : :fixnum)
                                          (df-cap : :fixnum))
  (using (s d :- streaming-ast-drafter)
    (let* ((in-code? (or s.in-fence? s.direct-code?))
           (ddepth   (length s.delim-stack))
           (avail    (fx- df-cap 1))
           (bud      (dec.ast-multihop-chain-budget +ast-max-chain+ avail in-code?)))
      (if (or (not in-code?) (fx< bud 2))
        (values #f #f 0 0 in-code? #f ddepth)
        (let ((prev-t (if (fx>= s.ring-len 2) (s32vector-ref s.tok-ring (fx- s.ring-len 2)) -1)))
          ;; Priority 1: Multi-hop live code / `<think>` pair or symbol-table continuation chain!
          (let-values (((mv mlen sym-ex?) (%ast-collect-multihop s prev-t cur-tok bud #t)))
            (cond
              ((and (s32vector? mv)
                    (streaming-ast-draft-admissible? #t (fx+ 1 mlen) df-cap))
               (let* ((n  (fx+ 1 mlen))
                      (tv (make-s32vector n 0))
                      (pv (make-s32vector n -1)))
                 (s32vector-set! tv 0 cur-tok)
                 (do ((i 0 (fx+ i 1))) ((fx>= i mlen))
                   (s32vector-set! tv (fx+ i 1) (s32vector-ref mv i))
                   (s32vector-set! pv (fx+ i 1) i))
                 (set! s.proposals (fx+ s.proposals 1))
                 (set! s.hits (fx+ s.hits 1))
                 (values tv pv n (fx+ 2 mlen) #t sym-ex? ddepth)))
              ;; Priority 2: Lean-verified block-indentation continuation (`ast-indent-continuation-admissible?`)!
              ((dec.ast-indent-continuation-admissible?
                 #t s.after-nl? s.last-line-col? (fx>= s.indent-tok 0) s.in-string?)
               (let-values (((iv ilen _iex?)
                             (%ast-collect-multihop s cur-tok s.indent-tok (fxmax 2 (fx- bud 1)) #t)))
                 (let* ((extra (if (and (s32vector? iv) (fx>= ilen 1)) (fxmin (fx- bud 1) ilen) 0))
                        (clen  (fx+ 1 extra))
                        (n     (fx+ 1 clen)))
                   (if (streaming-ast-draft-admissible? #t n df-cap)
                     (let ((tv (make-s32vector n 0))
                           (pv (make-s32vector n -1)))
                       (s32vector-set! tv 0 cur-tok)
                       (s32vector-set! tv 1 s.indent-tok)
                       (s32vector-set! pv 1 0)
                       (do ((i 0 (fx+ i 1))) ((fx>= i extra))
                         (s32vector-set! tv (fx+ i 2) (s32vector-ref iv i))
                         (s32vector-set! pv (fx+ i 2) (fx+ i 1)))
                       (set! s.proposals (fx+ s.proposals 1))
                       (set! s.indent-hits (fx+ s.indent-hits 1))
                       (values tv pv n (fx+ 1 clen) #t #t ddepth))
                     (values #f #f 0 0 #t #f ddepth)))))
              ;; Priority 3: Delimiter-stack closing chain when depth >= 2 and close tokens are known!
              ((and (not s.in-string?) (pair? s.delim-stack) (pair? (cdr s.delim-stack)))
               (let lp ((st s.delim-stack) (acc '()) (k 0))
                 (if (or (null? st) (fx>= k bud))
                   (let ((r (reverse acc)))
                     (if (streaming-ast-draft-admissible? #t (fx+ 1 (length r)) df-cap)
                       (let* ((clen (length r))
                              (n    (fx+ 1 clen))
                              (tv   (make-s32vector n 0))
                              (pv   (make-s32vector n -1)))
                         (s32vector-set! tv 0 cur-tok)
                         (let fill ((xs r) (i 0))
                           (when (pair? xs)
                             (s32vector-set! tv (fx+ i 1) (:- (car xs) :fixnum))
                             (s32vector-set! pv (fx+ i 1) i)
                             (fill (cdr xs) (fx+ i 1))))
                         (set! s.proposals (fx+ s.proposals 1))
                         (values tv pv n (fx+ 1 clen) #t #f ddepth))
                       (values #f #f 0 0 #t #f ddepth)))
                   (let ((ct (hash-get s.close-tok-tbl (char->integer (car st)))))
                     (if (fixnum? ct)
                       (lp (cdr st) (cons ct acc) (fx+ k 1))
                       (lp '() acc k))))))
              (else (values #f #f 0 0 #t #f ddepth)))))))))

;; Propose a strictly bounded (`<= df-cap`) linear auxiliary continuation anchored at
;; `cur-tok` (`toks[0] = cur-tok, pars[0] = -1, pars[i] = i - 1`).
;; Returns `(values toks-s32 pars-s32 len match-len)` or `(values #f #f 0 0)` on miss/prose.
(def (streaming-ast-drafter-propose! (d : streaming-ast-drafter)
                                     (cur-tok : :fixnum)
                                     (df-cap : :fixnum))
  (let-values (((tv pv n ml _ic _se _dd) (streaming-ast-drafter-propose-rich! d cur-tok df-cap)))
    (values tv pv n ml)))

(def (streaming-ast-drafter-stats (d : streaming-ast-drafter)) => :list
  (using (s d :- streaming-ast-drafter)
    `((in-code . ,(or s.in-fence? s.direct-code?))
      (delim-depth . ,(length s.delim-stack))
      (entries . ,(hash-length s.cont-table))
      (think-entries . ,(hash-length s.think-table))
      (sym-entries . ,(hash-length s.sym-table))
      (obs-tokens . ,s.obs-tokens)
      (proposals . ,s.proposals)
      (hits . ,s.hits)
      (spine-exts . ,s.spine-exts)
      (indent-hits . ,s.indent-hits)
      (multihop-exts . ,s.multihop-exts))))

(.def (StreamingAstDrafter. self [AlgorithmEngineBase.])
  feature-name:        'streaming-code-ast-auxiliary-drafter
  implementation-name: 'zero-gpu-multi-scope-streaming-ast-and-spine-extension-drafter
  zero-ulp-exact?:     #t
  admissible?:         streaming-ast-draft-admissible?
  grafted-total-nodes: streaming-ast-grafted-total-nodes
  create:              create-streaming-ast-drafter
  reset!:              streaming-ast-drafter-reset!
  begin-turn!:         streaming-ast-drafter-begin-turn!
  seed-prompt!:        streaming-ast-drafter-seed-prompt!
  observe-token!:      streaming-ast-drafter-observe-token!
  propose!:            streaming-ast-drafter-propose!
  propose-from-pair!:  streaming-ast-drafter-propose-from-pair!
  stats:               streaming-ast-drafter-stats)
