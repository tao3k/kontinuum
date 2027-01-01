;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Speculative Multi-Field Shortlist Wave Planner, Executor, & Prompt-Grounded
;;; Enum Guesser (`dfa-collapse-spec-wave.ss`), split from `dfa-collapse.ss`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/algorithms/nodecode-value-refutation-policy
                 +nvpr-max-shortlist-branch+)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
                 lr-state-expectation?
                 lr-state-expectation-literals lr-state-expectation-token-kinds
                 lr-state-expectation-forced-literal grammar-snapshot-state-expectation)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
                 lr-structural-oracle-state lr-structural-oracle-accepted?
                 lr-structural-oracle-fork lr-structural-oracle-advance-lexeme!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 spec-multi-field-rewind-pos
                 multi-field-grouped-wave-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos!
                 gpu-prog-oopp-compacted?
                 gpu-prog-ensure-batch-capacity!
                 gpu-prog-write-u32! gpu-prog-read-f32! gpu-prog-wait-ticket!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!
                 gpu-prog-recur-snapshot! gpu-prog-recur-restore!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder
                 graph-tape-encoder-shortlist-buf-id
                 graph-tape-encoder-shortlist-len graph-tape-set-shortlist!
                 graph-tape-submit-range!)
        "./dfa-collapse-helpers.ss")

(export
  %str-downcase
  %str-contains-ci?
  %strip-quotes
  %norm-sep-lc
  %strip-seps-lc
  %split-stems
  %ident-char?
  %filter-stack-legal-lits
  %advance-lr-forced-chain!
  %pick-spec-guess-grounded
  %index-of-fixnum
  %try-spec-multi-field-wave!
  %exec-spec-multi-field-plan!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%str-downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%str-contains-ci? (hay-lc : :string) (needle : :string)) => :boolean
  (let* ((nd (%str-downcase needle))
         (hn (string-length hay-lc))
         (nn (string-length nd)))
    (if (or (fx<= nn 0) (fx> nn hn))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (or (fx>= j nn)
                 (and (char=? (string-ref hay-lc (fx+ i j)) (string-ref nd j))
                      (chk (fx+ j 1)))))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%strip-quotes (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx>= n 2) (char=? (string-ref s 0) #\") (char=? (string-ref s (fx- n 1)) #\"))
      (substring s 1 (fx- n 1))
      s)))

(def (%norm-sep-lc (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((c (char-downcase (string-ref s i))))
        (string-set! out i (if (or (char=? c #\_) (char=? c #\-)) #\space c))))))

(def (%strip-seps-lc (s : :string)) => :string
  (let ((n (string-length s)) (out (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (get-output-string out))
      (let ((c (char-downcase (string-ref s i))))
        (unless (or (char=? c #\_) (char=? c #\-) (char-whitespace? c))
          (write-char c out))))))

(def (%split-stems (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st -1) (acc '())) => :list
      (cond
        ((fx>= i n)
         (reverse (if (and (fx>= st 0) (fx>= (fx- n st) 3)) (cons (substring s st n) acc) acc)))
        ((let ((c (string-ref s i))) (or (char-alphabetic? c) (char-numeric? c)))
         (lp (fx+ i 1) (if (fx< st 0) i st) acc))
        (else
         (lp (fx+ i 1) -1 (if (and (fx>= st 0) (fx>= (fx- i st) 3)) (cons (substring s st i) acc) acc)))))))

(def (%ident-char? (c : :char) (first? : :boolean)) => :boolean
  (if first?
    (or (char-alphabetic? c) (char=? c #\_))
    (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))))

;; Exact LR(1) stack-aware literal filter: prunes LR(0) merged FOLLOW terminals
;; that are illegal under the live parser stack (`lr-structural-oracle-fork` O(1)),
;; collapsing false multi-way states on reused nonterminals back into 0-DRAM forced steps!
(def (%filter-stack-legal-lits raw (lits : :list)) => :list
  (let lp ((xs lits) (acc '())) => :list
    (if (null? xs)
      (reverse acc)
      (let ((lit (:- (car xs) :string)))
        (let-values (((_if fk) (lr-structural-oracle-fork raw)))
          (lp (cdr xs)
              (if (and fk (lr-structural-oracle-advance-lexeme! fk lit))
                (cons lit acc)
                acc)))))))

(def (%advance-lr-forced-chain! snap raw (max-steps : :fixnum)) => :string
  (let ((out (open-output-string)))
    (let lp ((steps 0) (prev-word? #f))
      (if (or (fx>= steps max-steps) (lr-structural-oracle-accepted? raw))
        (get-output-string out)
        (let* ((sid   (lr-structural-oracle-state raw))
               (exp   (grammar-snapshot-state-expectation snap sid))
               (fl0   (and (lr-state-expectation? exp) (lr-state-expectation-forced-literal exp)))
               (fl    (cond
                        ((and (string? fl0) (fx> (string-length fl0) 0)) fl0)
                        ((and (lr-state-expectation? exp)
                              (null? (lr-state-expectation-token-kinds exp))
                              (pair? (lr-state-expectation-literals exp)))
                         (let ((leg (%filter-stack-legal-lits raw (lr-state-expectation-literals exp))))
                           (and (pair? leg) (null? (cdr leg)) (car leg))))
                        (else #f))))
          (if (and (string? fl) (fx> (string-length fl) 0)
                   (lr-structural-oracle-advance-lexeme! raw fl))
            (let* ((fn    (string-length fl))
                   (st-w? (%ident-char? (string-ref fl 0) #t))
                   (en-w? (or (%ident-char? (string-ref fl (fx- fn 1)) #f)
                              (char=? (string-ref fl (fx- fn 1)) #\;))))
              (when (and prev-word? st-w?) (write-char #\space out))
              (display fl out)
              (lp (fx+ steps 1) en-w?))
            (get-output-string out)))))))

;; Zero-GPU prompt-grounded & prefix-prior enum guesser (`SG-6a` + `SG-8b`).
(def (%pick-spec-guess-grounded (prompt-norm : :string) (prompt-compact : :string)
                                (prior-pfx : :string) (sid : :fixnum) (lits : :list))
  (or
    (and (fx> (string-length prompt-norm) 0)
         (let lp ((xs lits))
           (cond
             ((null? xs) #f)
             ((let* ((core (%strip-quotes (:- (car xs) :string)))
                     (cn   (%norm-sep-lc core)))
                (and (fx>= (string-length cn) 2) (%str-contains-ci? prompt-norm cn)))
              (:- (car xs) :string))
             (else (lp (cdr xs))))))
    (and (fx> (string-length prompt-compact) 0)
         (let lp ((xs lits) (best #f) (best-sc 0) (tied? #f))
           (if (null? xs)
             (and (not tied?) (fx> best-sc 0) best)
             (let* ((lit   (:- (car xs) :string))
                    (stems (%split-stems (%str-downcase (%strip-quotes lit))))
                    (sc    (let chk ((ss stems) (s 0))
                             (if (null? ss) s
                               (let ((st (:- (car ss) :string)))
                                 (chk (cdr ss) (if (%str-contains-ci? prompt-compact st) (fx+ s (string-length st)) s)))))))
               (cond
                 ((fx> sc best-sc) (lp (cdr xs) lit sc #f))
                 ((and (fx> sc 0) (fx= sc best-sc)) (lp (cdr xs) best best-sc #t))
                 (else (lp (cdr xs) best best-sc tied?)))))))
    (%dfa-lookup-field-prior prior-pfx sid lits)))

(def (%index-of-fixnum (xs : :list) (v : :fixnum)) => :fixnum
  (let lp ((cur xs) (i 0 :- :fixnum)) => :fixnum
    (cond ((null? cur) -1)
          ((fx= (:- (car cur) :fixnum) v) i)
          (else (lp (cdr cur) (fx+ i 1))))))

;; `SG-6a` + `SG-8b`: Shortlist-Fused Multi-Field Speculative Verification in ONE
;; `B <= fused-cap` wave (`lm-off = 0` + `mg_lmhead_shortlist` `v-sh in {64, 240}`).
(def (%try-spec-multi-field-wave!
       rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
       (vocab : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum) (fused-cap : :fixnum)
       snap raw (prompt-norm : :string) (prompt-compact : :string) (prior-pfx : :string)
       (pend0 : :list) (first-in-tok : :fixnum)
       (lits0 : :list) (lw0? : :boolean) (emit-text-str! : :procedure)
       (open-span-runner-opt #f) (has-open? : :boolean := #f)
       (is-rec? : :boolean := #f))
  (let* ((base-p (if (pair? pend0) pend0 (list first-in-tok)))
         (b0     (length base-p)))
    (if (or (fx< b2 0) (fx< sl-buf 0) (fx<= nops 0) (fx>= b0 fused-cap))
      (values #f pend0 0 0 lw0? #f)
      (let-values (((_if fk) (lr-structural-oracle-fork raw)))
        (if (not fk)
          (values #f pend0 0 0 lw0? #f)
          (let pack-lp ((cur-toks base-p) (cur-lits lits0) (cur-lw? lw0?)
                        (cps-rev '()) (fields 0))
            (let* ((cur-sid  (lr-structural-oracle-state fk))
                   (cands    (map (lambda (s) (cons s (%dfa-encode-text-cached rt s))) cur-lits))
                   (pfx      (%lists-common-prefix (map cdr cands)))
                   (plen     (length pfx))
                   (cand-1st (map (lambda (c) (let ((r (%drop-n (cdr c) plen))) (cons (car c) r))) cands))
                   (all-nonempty? (let chk ((xs cand-1st))
                                    (or (null? xs) (and (pair? (cdr (car xs))) (chk (cdr xs))))))
                   (dec-toks (if (fx> plen 0) (append cur-toks pfx) cur-toks))
                   (dec-len  (length dec-toks))
                   (row-idx  (fx- dec-len 1)))
              (if (or (not all-nonempty?) (fx> dec-len fused-cap))
                (%exec-spec-multi-field-plan!
                  rt prog tenc b2 nops vocab sl-buf sl-cap fused-cap snap raw prior-pfx pend0 cur-toks (reverse cps-rev) fields lw0? emit-text-str! open-span-runner-opt has-open? is-rec?)
                (let* ((guess0     (%pick-spec-guess-grounded prompt-norm prompt-compact prior-pfx cur-sid cur-lits))
                       (guess      (or guess0 (:- (car cur-lits) :string)))
                       (grounded?  (and (string? guess0) #t))
                       (g-pair     (assoc guess cand-1st))
                       (g-rem      (if g-pair (cdr g-pair) '()))
                       (g-first    (if (pair? g-rem) (car g-rem) -1))
                       (g-ok?      (and (or grounded? (fx<= (length cur-lits) 3))
                                        (pair? g-rem)
                                        (lr-structural-oracle-advance-lexeme! fk guess)))
                       (gn         (string-length guess))
                       (lw-g?      (and (fx> gn 0) (%ident-char? (string-ref guess (fx- gn 1)) #f)))
                       (chain0     (if g-ok? (%advance-lr-forced-chain! snap fk 64) ""))
                       (clen0      (string-length chain0))
                       (sep-c?     (and lw-g? (fx> clen0 0) (%ident-char? (string-ref chain0 0) #t)))
                       (chain-str  (if sep-c? (string-append " " chain0) chain0))
                       (clen       (string-length chain-str))
                       (lw-c?      (if (fx> clen 0) (%ident-char? (string-ref chain-str (fx- clen 1)) #f) lw-g?))
                       (chain-toks (if (fx> clen 0) (%dfa-encode-text-cached rt chain-str) '()))
                       (exp-nxt    (and g-ok? (not (lr-structural-oracle-accepted? fk))
                                        (grammar-snapshot-state-expectation snap (lr-structural-oracle-state fk))))
                       (kinds-nxt  (if (lr-state-expectation? exp-nxt) (lr-state-expectation-token-kinds exp-nxt) '()))
                       (raw-l-nxt  (if (lr-state-expectation? exp-nxt) (lr-state-expectation-literals exp-nxt) '()))
                       (lits-nxt   (if (and (null? kinds-nxt) (pair? raw-l-nxt) (pair? (cdr raw-l-nxt)))
                                     (%filter-stack-legal-lits fk raw-l-nxt)
                                     '()))
                       (all-w-nxt? (and lw-c? (pair? lits-nxt)
                                        (let chk ((xs lits-nxt))
                                          (or (null? xs)
                                              (let ((s (:- (car xs) :string)))
                                                (and (fx> (string-length s) 0)
                                                     (%ident-char? (string-ref s 0) #t)
                                                     (chk (cdr xs))))))))
                       (sp-toks    (if all-w-nxt? (%dfa-encode-text-cached rt " ") '()))
                       (after-toks (append g-rem chain-toks sp-toks))
                       (full-toks  (append dec-toks after-toks))
                       (full-len   (length full-toks))
                       (cp         (vector row-idx cand-1st pfx guess g-first g-rem chain-str chain-toks all-w-nxt? lw-c? (lr-structural-oracle-accepted? fk) 0 cur-sid)))
                  (cond
                    ((and g-ok? (pair? lits-nxt) (pair? (cdr lits-nxt)) (fx<= full-len (fx- fused-cap 1))
                          (fx< (length lits-nxt) +nvpr-max-shortlist-branch+))
                     (pack-lp full-toks lits-nxt (if all-w-nxt? #f lw-c?) (cons cp cps-rev) (fx+ fields 1)))
                    (else
                     (let* ((final-toks dec-toks)
                            (final-cps  (reverse (cons (vector row-idx cand-1st pfx guess g-first g-rem chain-str chain-toks #f lw-c? (lr-structural-oracle-accepted? fk) 0 cur-sid)
                                                       cps-rev))))
                       (%exec-spec-multi-field-plan!
                         rt prog tenc b2 nops vocab sl-buf sl-cap fused-cap snap raw prior-pfx pend0 final-toks final-cps (fx+ fields 1) lw0? emit-text-str! open-span-runner-opt has-open? is-rec?)))))))))))))

(def (%exec-spec-multi-field-plan!
       rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
       (vocab : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum) (fused-cap : :fixnum)
       snap raw (prior-pfx : :string) (orig-pend : :list) (toks : :list) (cps : :list) (fields : :fixnum) (lw0? : :boolean)
       (emit-text-str! : :procedure) (open-span-runner-opt #f) (has-open? : :boolean := #f)
       (is-rec? : :boolean := #f))
  (let* ((B       (length toks))
         (u-toks  (%dedup-fixnums
                    (let collect ((xs cps) (acc '()))
                      (if (null? xs) (reverse acc)
                        (let ((c1s (vector-ref (car xs) 1)))
                          (collect (cdr xs)
                                   (let inner ((ys c1s) (a acc))
                                     (if (null? ys) a
                                       (let ((rem (cdr (car ys))))
                                         (inner (cdr ys) (if (pair? rem) (cons (car rem) a) a)))))))))))
         (u-cnt   (length u-toks))
         (nb-pad  (cond ((fx<= u-cnt 4) 4)
                        ((fx<= u-cnt 15) 15)
                        (else 0)))
         (eff-cap (if (fx>= fields 2) fused-cap (fxmin fused-cap 16)))
         (v-sh    (fx* nb-pad 16)))
    (if (not (and (pair? cps)
                  (multi-field-grouped-wave-admissible?
                    is-rec? B fields eff-cap u-cnt 15 is-rec? (gpu-prog-oopp-compacted? prog))
                  (fx> nb-pad 0)
                  (fx<= v-sh sl-cap) (fx<= v-sh vocab)))
      (values #f orig-pend 0 0 lw0? #f)
      (let* ((sl-u32 (make-u32vector v-sh 0))
             (tokB   (make-s32vector B 0))
             (outB   (make-s32vector B -1))
             (st4    (make-u32vector 4 0))
             (b2-n   (fx* B nb-pad))
             (b2-f32 (make-f32vector b2-n 0.0))
             (pad-id (:- (car u-toks) :fixnum)))
        (let fill-p ((i 0) (xs toks))
          (when (pair? xs)
            (s32vector-set! tokB i (:- (car xs) :fixnum))
            (fill-p (fx+ i 1) (cdr xs))))
        (let fill-sl ((j 0) (xs u-toks))
          (when (fx< j nb-pad)
            (let ((tid  (if (pair? xs) (:- (car xs) :fixnum) pad-id))
                  (base (fx* j 16)))
              (do ((k 0 (fx+ k 1))) ((fx>= k 16))
                (u32vector-set! sl-u32 (fx+ base k) tid))
              (fill-sl (fx+ j 1) (if (pair? xs) (cdr xs) '())))))
        (gpu-prog-ensure-batch-capacity! prog B)
        (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
        (let ((old-b (graph-tape-encoder-shortlist-buf-id tenc))
              (old-l (graph-tape-encoder-shortlist-len tenc))
              (pos0  (:- (gpu-prog-pos prog) :fixnum)))
          (dynamic-wind
            (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
            (lambda ()
              ;; When `is-rec?` and `B >= 2` (guaranteed by `multi-field-grouped-wave-admissible?`),
              ;; `gpu-prog-begin-wave! ... save-rec=1` already fuses `%emit-snap-rec!` at `op-start = 0`
              ;; inside the single wave CB (`2 CB -> 1 CB`, -50% GDN snapshot blits, 0 extra GPU wait!).
              (let* ((_snap (when (and is-rec? (fx<= B 1)) (gpu-prog-recur-snapshot! prog)))
                     (r2 (%with-phase-cert prog 'stage-b-shortlist
                           (lambda ()
                             (let* ((r0 (gpu-prog-begin-wave! prog tokB B (if is-rec? 1 0) #f))
                                    (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops B pos0 1 0) -1))
                                    (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                               (if (fx= r1 0) (gpu-prog-end-wave! prog B 1 1 outB st4) -1))))))
                (if (not (fx= r2 0))
                  (begin
                    (when is-rec? (gpu-prog-recur-restore! prog))
                    (values #f orig-pend 0 0 lw0? #f))
                  (begin
                    (gpu-prog-read-f32! prog b2 0 b2-f32 b2-n)
                    (atomic-fxbox-fetch-add! *dfa-shortlist-hops* 1 (memory-order relaxed))
                    (let walk ((rem-cps cps) (em-acc 0) (lw-cur lw0?) (idx 0))
                      (if (null? rem-cps)
                        (begin
                          (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                          (values #t '() em-acc 1 lw-cur (lr-structural-oracle-accepted? raw)))
                        (let* ((cp        (car rem-cps))
                               (row-idx   (:- (vector-ref cp 0) :fixnum))
                               (cand-1st  (vector-ref cp 1))
                               (guess     (:- (vector-ref cp 3) :string))
                               (g-rem     (vector-ref cp 5))
                               (chain-str (:- (vector-ref cp 6) :string))
                               (chain-toks (vector-ref cp 7))
                               (sp-next?  (vector-ref cp 8))
                               (lw-c?     (vector-ref cp 9))
                               (cp-sid    (if (fx>= (vector-length cp) 13) (:- (vector-ref cp 12) :fixnum) -1))
                               (ftoks     (%dedup-fixnums (map (lambda (c) (car (cdr c))) cand-1st)))
                               (row-base  (fx* row-idx nb-pad))
                               (win-tid
                                 (let best ((xs ftoks) (bt -1) (bv -1.0e30))
                                   (if (null? xs) bt
                                     (let* ((ft (:- (car xs) :fixnum))
                                            (ui (%index-of-fixnum u-toks ft))
                                            (lv (if (fx>= ui 0) (f32vector-ref b2-f32 (fx+ row-base ui)) -1.0e30)))
                                       (if (> lv bv)
                                         (best (cdr xs) ft lv)
                                         (best (cdr xs) bt bv))))))
                               (matches   (let mf ((xs cand-1st) (acc '()))
                                            (if (null? xs) (reverse acc)
                                              (let ((c (car xs)))
                                                (mf (cdr xs)
                                                    (if (and (pair? (cdr c)) (fx= (car (cdr c)) win-tid))
                                                      (cons c acc)
                                                      acc)))))))
                          (cond
                            ((and (pair? matches) (null? (cdr matches))
                                  (string=? (car (car matches)) guess)
                                  (lr-structural-oracle-advance-lexeme! raw guess))
                             (when (fx>= cp-sid 0) (%dfa-record-field-prior! prior-pfx cp-sid guess))
                             (emit-text-str! guess)
                             (let* ((em1 (fx+ em-acc (fxmax 1 (fxquotient (fx+ (string-length guess) 3) 4))))
                                    (is-last? (null? (cdr rem-cps))))
                               (if (not is-last?)
                                 (begin
                                   (when (fx> (string-length chain-str) 0)
                                     (%advance-lr-forced-chain! snap raw 64)
                                     (emit-text-str! chain-str)
                                     (atomic-fxbox-fetch-add! *dfa-zero-gpu-ff-bytes* (string-length chain-str) (memory-order relaxed)))
                                   (when sp-next? (emit-text-str! " "))
                                   (walk (cdr rem-cps)
                                         (fx+ em1 (if (fx> (string-length chain-str) 0)
                                                    (fxmax 1 (fxquotient (fx+ (string-length chain-str) 3) 4))
                                                    0))
                                         (if sp-next? #f lw-c?)
                                         (fx+ idx 1)))
                                 (let* ((take-a    (if (fx>= (vector-length cp) 12) (:- (vector-ref cp 11) :fixnum) (length g-rem)))
                                        (after-all (append g-rem chain-toks))
                                        (rem-after (%drop-n after-all take-a)))
                                   (when (fx> (string-length chain-str) 0)
                                     (%advance-lr-forced-chain! snap raw 64)
                                     (emit-text-str! chain-str)
                                     (atomic-fxbox-fetch-add! *dfa-zero-gpu-ff-bytes* (string-length chain-str) (memory-order relaxed)))
                                   (let ((em2 (fx+ em1 (if (fx> (string-length chain-str) 0)
                                                         (fxmax 1 (fxquotient (fx+ (string-length chain-str) 3) 4))
                                                         0))))
                                     (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                                     (if (or (lr-structural-oracle-accepted? raw) (pair? rem-after))
                                       (values #t rem-after em2 1 lw-c? (lr-structural-oracle-accepted? raw))
                                       (let ((r-tgt (fx+ pos0 (fx- B 1))))
                                         (%recur-rewind-gdn! prog is-rec? pos0 B r-tgt)
                                         (gpu-prog-set-pos! prog r-tgt)
                                         (values #t (list (s32vector-ref tokB (fx- B 1))) em2 1 lw-c? #f))))))))
                            ((and (pair? matches) (null? (cdr matches))
                                  (lr-structural-oracle-advance-lexeme! raw (car (car matches))))
                             (let* ((alt     (:- (car (car matches)) :string))
                                    (alt-rem (cdr (car matches)))
                                    (an      (string-length alt))
                                    (lw-a?   (and (fx> an 0) (%ident-char? (string-ref alt (fx- an 1)) #f)))
                                    (r-tgt   (spec-multi-field-rewind-pos pos0 B row-idx #t)))
                               (when (fx>= cp-sid 0) (%dfa-record-field-prior! prior-pfx cp-sid alt))
                               (%recur-rewind-gdn! prog is-rec? pos0 B r-tgt)
                               (gpu-prog-set-pos! prog r-tgt)
                               (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                               (emit-text-str! alt)
                               (values #t alt-rem
                                       (fx+ em-acc (fxmax 1 (fxquotient (fx+ an 3) 4)))
                                       1 lw-a? (lr-structural-oracle-accepted? raw))))
                            (else
                             (let ((r-tgt (spec-multi-field-rewind-pos pos0 B row-idx #f)))
                               (%recur-rewind-gdn! prog is-rec? pos0 B r-tgt)
                               (gpu-prog-set-pos! prog r-tgt)
                               (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                               (if (fx= idx 0)
                                 (values #f (list (s32vector-ref tokB row-idx)) 0 1 lw-cur #f)
                                 (values #t (list (s32vector-ref tokB row-idx)) em-acc 1 lw-cur #f))))))))))))
            (lambda () (graph-tape-set-shortlist! tenc old-b old-l))))))))
