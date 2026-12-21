;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter
;;; Feature:   Zero-GPU Incremental Streaming Code-AST Auxiliary Drafter (`SG-3`,
;;;            `ShannonStructuredIrUnificationAndAstCollapseLaw.lean`).
;;;
;;; Tracks live code fences (````scheme / ```json / ```python / ```rust / ...```),
;;; incremental delimiter stacks (`(`, `[`, `{`, `"`), and in-scope AST token
;;; continuations (`O(1)` per observed token, POO/hash-memoized, ZERO GPU cost,
;;; ZERO distribution shift — strictly `0-ULP` GPU-verified in spare verify slots).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/`, ZERO mutexes, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(export
  streaming-ast-draft-admissible?
  streaming-ast-grafted-total-nodes
  (struct-out streaming-ast-drafter)
  create-streaming-ast-drafter
  streaming-ast-drafter-reset!
  streaming-ast-drafter-in-code?
  streaming-ast-drafter-delim-depth
  streaming-ast-drafter-observe-token!
  streaming-ast-drafter-propose!
  streaming-ast-drafter-stats
  StreamingAstDrafter.)

;; ============================================================================
;; 1. Exact Lean-Bound `SG-3` Admission & Bounded-Graft Predicates
;; ============================================================================

;; Exact mirror of `streamingAstDraftAdmissible` in
;; `ShannonStructuredIrUnificationAndAstCollapseLaw.lean`:
;; activates strictly inside live code contexts with non-trivial continuations
;; (`cand-len >= 2`) and `df-cap >= 2`, NEVER on plain prose!
(def (streaming-ast-draft-admissible?
       (in-code? : :boolean) (cand-len : :fixnum) (df-cap : :fixnum)) => :boolean
  (and in-code? (fx>= cand-len 2) (fx>= df-cap 2)))

;; Exact mirror of `streamingAstGraftedTotalNodes`:
;; total verify nodes after grafting never exceeds `df-cap`.
(def (streaming-ast-grafted-total-nodes
       (df-nodes : :fixnum) (ast-cand-len : :fixnum) (df-cap : :fixnum)) => :fixnum
  (fxmin df-cap (fx+ df-nodes (if (fx> ast-cand-len 0) (fx- ast-cand-len 1) 0))))

;; ============================================================================
;; 2. Incremental Delimiter-Stack & Scoped Code-Token Continuation Drafter
;; ============================================================================

(def +ast-max-entries+ 256)
(def +ast-max-chain+   6)

(defstruct streaming-ast-drafter
  ((in-fence?     : :boolean)
   (direct-code?  : :boolean)
   (in-string?    : :boolean)
   (str-escape?   : :boolean)
   (backtick-run  : :fixnum)
   (delim-stack   : :list)       ;; stack of expected closing chars (#\) #\] #\})
   (tok-ring      : :s32vector)  ;; rolling window of last 8 observed code token IDs
   (ring-len      : :fixnum)
   (prev-tok      : :fixnum)
   (cont-table    : :t)          ;; hash-table-eqv: `(key -> s32vector)` of next-tok chains
   (close-tok-tbl : :t)          ;; hash-table-eqv: `(char-int -> s32vector)` observed close tokens
   (obs-tokens    : :fixnum)
   (proposals     : :fixnum)
   (hits          : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#streaming-ast-drafter)

(def (create-streaming-ast-drafter) => streaming-ast-drafter
  (make-streaming-ast-drafter
    #f #f #f #f 0 '()
    (make-s32vector 8 -1) 0 -1
    (make-hash-table-eqv)
    (make-hash-table-eqv)
    0 0 0))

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
    (hash-clear! s.close-tok-tbl)
    (set! s.obs-tokens 0))
  (void))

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

(def (%ast-record-continuation! (s : streaming-ast-drafter) (tid : :fixnum)) => :void
  (let ((rlen s.ring-len)
        (ring s.tok-ring))
    ;; Record multi-token chain behind recent anchors inside the active code block.
    (when (and (fx>= rlen 2) (fx< (hash-length s.cont-table) +ast-max-entries+))
      (let* ((a2 (s32vector-ref ring (fx- rlen 2)))
             (a1 (s32vector-ref ring (fx- rlen 1)))
             (pk (%ast-pair-key a2 a1))
             (old (hash-get s.cont-table pk)))
        (if (s32vector? old)
          (let ((ol (s32vector-length old)))
            (when (and (fx< ol +ast-max-chain+)
                       (not (fx= (s32vector-ref old 0) tid)))
              (let ((nv (make-s32vector 1 tid)))
                (hash-put! s.cont-table pk nv))))
          (hash-put! s.cont-table pk (make-s32vector 1 tid)))))
    ;; Extend existing 2-token -> chain entries when consecutive tokens follow!
    (when (fx>= rlen 3)
      (let* ((k-idx (fxmax 0 (fx- rlen +ast-max-chain+))))
        (let lp ((j k-idx))
          (when (fx<= (fx+ j 2) rlen)
            (let* ((a2  (s32vector-ref ring j))
                   (a1  (s32vector-ref ring (fx+ j 1)))
                   (pk  (%ast-pair-key a2 a1))
                   (rem (fx- rlen (fx+ j 2)))
                   (len (fxmin +ast-max-chain+ (fx+ rem 1))))
              (when (and (fx>= len 2) (fx< (hash-length s.cont-table) +ast-max-entries+))
                (let ((nv (make-s32vector len 0)))
                  (do ((m 0 (fx+ m 1))) ((fx>= m rem))
                    (s32vector-set! nv m (s32vector-ref ring (fx+ j (fx+ 2 m)))))
                  (s32vector-set! nv rem tid)
                  (hash-put! s.cont-table pk nv))))
            (lp (fx+ j 1))))))
    ;; Push `tid` into 8-slot rolling ring.
    (if (fx< rlen 8)
      (begin
        (s32vector-set! ring rlen tid)
        (set! s.ring-len (fx+ rlen 1)))
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i 7))
          (s32vector-set! ring i (s32vector-ref ring (fx+ i 1))))
        (s32vector-set! ring 7 tid)))
    (set! s.prev-tok tid))
  (void))

(def (%ast-scan-piece! (s : streaming-ast-drafter) (tid : :fixnum) (piece : :string)) => :void
  (let ((n (string-length piece))
        (only-close-ch #f))
    (when (and (fx= n 1)
               (let ((c0 (string-ref piece 0)))
                 (or (char=? c0 #\)) (char=? c0 #\]) (char=? c0 #\}))))
      (set! only-close-ch (string-ref piece 0)))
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
             ;; Direct code detection on raw S-expr / JSON / braced output (no fence needed).
             (when (and (not s.in-fence?) (not s.direct-code?)
                        (fx<= s.obs-tokens 4)
                        (or (char=? c #\() (char=? c #\{) (char=? c #\[)))
               (set! s.direct-code? #t))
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

(def (streaming-ast-drafter-observe-token! (d : streaming-ast-drafter)
                                           (tid : :fixnum)
                                           (piece : :string)) => :void
  (using (s d :- streaming-ast-drafter)
    (set! s.obs-tokens (fx+ s.obs-tokens 1))
    (%ast-scan-piece! s tid piece)
    (when (or s.in-fence? s.direct-code?)
      (%ast-record-continuation! s tid)))
  (void))

;; Propose a strictly bounded (`<= df-cap`) linear auxiliary continuation anchored at
;; `cur-tok` (`toks[0] = cur-tok, pars[0] = -1, pars[i] = i - 1`).
;; Returns `(values toks-s32 pars-s32 len match-len)` or `(values #f #f 0 0)` on miss/prose.
(def (streaming-ast-drafter-propose! (d : streaming-ast-drafter)
                                     (cur-tok : :fixnum)
                                     (df-cap : :fixnum))
  (using (s d :- streaming-ast-drafter)
    (let ((in-code? (or s.in-fence? s.direct-code?)))
      (if (or (not in-code?) (fx< df-cap 2))
        (values #f #f 0 0)
        (let* ((max-add (fxmin +ast-max-chain+ (fx- df-cap 1)))
               ;; Priority 1: Exact in-scope AST `(prev-tok, cur-tok)` token chain!
               (pk      (and (fx>= s.ring-len 2)
                             (%ast-pair-key (s32vector-ref s.tok-ring (fx- s.ring-len 2)) cur-tok)))
               (chain   (and pk (hash-get s.cont-table pk))))
          (cond
            ((and (s32vector? chain)
                  (let ((clen (fxmin max-add (s32vector-length chain))))
                    (streaming-ast-draft-admissible? in-code? (fx+ 1 clen) df-cap)))
             (let* ((clen (fxmin max-add (s32vector-length chain)))
                    (n    (fx+ 1 clen))
                    (tv   (make-s32vector n 0))
                    (pv   (make-s32vector n -1)))
               (s32vector-set! tv 0 cur-tok)
               (do ((i 0 (fx+ i 1))) ((fx>= i clen))
                 (s32vector-set! tv (fx+ i 1) (s32vector-ref chain i))
                 (s32vector-set! pv (fx+ i 1) i))
               (set! s.proposals (fx+ s.proposals 1))
               (set! s.hits (fx+ s.hits 1))
               (values tv pv n (fx+ 2 clen))))
            ;; Priority 2: Delimiter-stack closing chain when depth >= 2 and single-char close tokens are known!
            ((and (not s.in-string?) (pair? s.delim-stack) (pair? (cdr s.delim-stack)))
             (let lp ((st s.delim-stack) (acc '()) (k 0))
               (if (or (null? st) (fx>= k max-add))
                 (let ((r (reverse acc)))
                   (if (streaming-ast-draft-admissible? in-code? (fx+ 1 (length r)) df-cap)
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
                       (values tv pv n (fx+ 1 clen)))
                     (values #f #f 0 0)))
                 (let ((ct (hash-get s.close-tok-tbl (char->integer (car st)))))
                   (if (fixnum? ct)
                     (lp (cdr st) (cons ct acc) (fx+ k 1))
                     (lp '() acc k))))))
            (else (values #f #f 0 0))))))))

(def (streaming-ast-drafter-stats (d : streaming-ast-drafter)) => :list
  (using (s d :- streaming-ast-drafter)
    `((in-code . ,(or s.in-fence? s.direct-code?))
      (delim-depth . ,(length s.delim-stack))
      (entries . ,(hash-length s.cont-table))
      (obs-tokens . ,s.obs-tokens)
      (proposals . ,s.proposals)
      (hits . ,s.hits))))

(.def (StreamingAstDrafter. self [AlgorithmEngineBase.])
  feature-name:        'streaming-code-ast-auxiliary-drafter
  implementation-name: 'zero-gpu-incremental-delimiter-and-scoped-ast-drafter
  zero-ulp-exact?:     #t
  admissible?:         streaming-ast-draft-admissible?
  grafted-total-nodes: streaming-ast-grafted-total-nodes
  create:              create-streaming-ast-drafter
  reset!:              streaming-ast-drafter-reset!
  observe-token!:      streaming-ast-drafter-observe-token!
  propose!:            streaming-ast-drafter-propose!
  stats:               streaming-ast-drafter-stats)
