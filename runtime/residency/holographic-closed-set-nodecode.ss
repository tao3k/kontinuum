;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rule (`ND-1c`): Unified Scale-Free `KONTGAR1` x Quotient-DFA
;;; Closed-Set `K = 0` No-Decode Executor (`runtime/residency/holographic-closed-set-nodecode.ss`).
;;;
;;; Fuses the mounted `10M+` `KONTGAR1` focal causal cut with:
;;;   - `deg == 1`: `0`-GPU CPU fast-forward (`+nd-action-zero-gpu-ff+`),
;;;   - `2 <= deg <= 64`: Single-wave Fused Query-Prefill + `mg_lmhead_shortlist`
;;;     (`lm_off = fpl`, `lmB = 1`, `M * 16` LM-head rows instead of full vocab)
;;;     with up to `4` trie hops, chain-rule additive risk `Σ R_h^LCB <= 105 mnats`,
;;;     strict-prefix EOS disambiguation, `stale-in-cut == 0` defeat guard,
;;;     and automatic Fano computational-deficit escape (`+nd-action-fano-escape+`).
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO raw mutexes, `unwind-protect` GPU buffer cleanup.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law persistent-shortlist-buf-reusable?)
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/full-line-nodecode-closure
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/pre-mount-hydration-and-topic-lifecycle
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder
                 graph-tape-encoder-shortlist-buf-id
                 graph-tape-encoder-shortlist-len
                 graph-tape-set-shortlist!
                 graph-tape-submit-range!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        "epistemic-chat-session.ss")

(export
  (struct-out nd-closed-set-result)
  nd-execute-closed-set-collapse!
  nd3-execute-coalesced-closed-set-batch!)

(def +mg-op-lm-head-argmax+ 20)
(def +nd-shortlist-buf-cache+ (make-concurrent-table 8 eq? eq?-hash))

;; Reuse a monotonic persistent shortlist buffer per `prog` so `shortlist-buf-id` stays
;; constant across hops and `sb-cache` keys never churn on per-hop alloc/free.
(def (%nd-ensure-shortlist-buf! prog (need-len : :fixnum)) => :fixnum
  (let* ((cur  (concurrent-table-ref +nd-shortlist-buf-cache+ prog #f))
         (bid0 (if (pair? cur) (:- (car cur) :fixnum) -1))
         (cap0 (if (pair? cur) (:- (cdr cur) :fixnum) 0)))
    (if (persistent-shortlist-buf-reusable? bid0 cap0 need-len)
      bid0
      (let* ((alloc-len (fxmax 1024 need-len))
             (nbid      (gpu-prog-alloc-raw-buf! prog (fx* alloc-len 4) 0)))
        (when (fx>= nbid 0)
          (concurrent-table-set! +nd-shortlist-buf-cache+ prog (cons nbid alloc-len))
          (when (fx>= bid0 0)
            (gpu-prog-free-buf! prog bid0)))
        nbid))))

(defstruct nd-closed-set-result
  ((collapsed?       : :boolean)
   (action-code      : :fixnum)    ;; `0 = zero-gpu-ff`, `1 = shortlist`, `2 = fano-escape`
   (reason           : :symbol)
   (winner-text      : :string)
   (winner-ids       : :list)
   (hops-used        : :fixnum)
   (waves-used       : :fixnum)
   (sum-risk-mnats   : :fixnum)
   (min-winner-bp    : :fixnum)
   (min-margin-bp    : :fixnum)
   (wall-ms          : :flonum))
  transparent: #t
  final: #t)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%find-lmhead-blk-val-buf prog) => :fixnum
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum))
        (op   (make-u32vector 40 0)))
    (let lp ((i (fx- nops 1))) => :fixnum
      (if (fx< i 0)
        -1
        (begin
          (gpu-prog-read-op prog i op)
          (if (fx= (u32vector-ref op 0) +mg-op-lm-head-argmax+)
            (:- (u32vector-ref op 3) :fixnum)
            (lp (fx- i 1))))))))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-n (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '())) => :list
    (if (or (fx>= i k) (null? cur)) (reverse acc) (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))))

(def (%drop-n (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (i 0)) => :list
    (if (or (fx>= i k) (null? cur)) (:- cur :list) (lp (cdr cur) (fx+ i 1)))))

(def (%list-common-prefix (a : :list) (b : :list)) => :list
  (let lp ((xs a) (ys b) (acc '())) => :list
    (if (and (pair? xs) (pair? ys) (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum)))
      (lp (cdr xs) (cdr ys) (cons (car xs) acc))
      (reverse acc))))

(def (%lists-common-prefix (xss : :list)) => :list
  (if (null? xss) '()
    (let lp ((cur (cdr xss)) (pfx (:- (car xss) :list))) => :list
      (if (or (null? cur) (null? pfx)) (:- pfx :list)
        (lp (cdr cur) (%list-common-prefix (:- pfx :list) (:- (car cur) :list)))))))

(def (%dedup-fixnums (xs : :list)) => :list
  (let lp ((cur xs) (seen '()) (acc '())) => :list
    (cond ((null? cur) (reverse acc))
          ((memv (car cur) seen) (lp (cdr cur) seen acc))
          (else (lp (cdr cur) (cons (car cur) seen) (cons (car cur) acc))))))

(def (%has-strict-prefix? (tok-lists : :list)) => :boolean
  (let outer ((xs tok-lists))
    (if (null? xs)
      #f
      (let ((a (:- (car xs) :list)))
        (if (let inner ((ys tok-lists))
              (and (pair? ys)
                   (let ((b (:- (car ys) :list)))
                     (or (and (fx< (length a) (length b))
                              (equal? a (%take-n b (length a))))
                         (inner (cdr ys))))))
          #t
          (outer (cdr xs)))))))

(def (%logits->winner-bp (logits : :f32vector) (n : :fixnum))
  (let* ((max-l (let lp ((i 0) (m -1.0e30))
                  (if (fx>= i n) m (lp (fx+ i 1) (flmax m (f32vector-ref logits i))))))
         (exps  (make-f64vector n 0.0))
         (sum-e (let lp ((i 0) (s 0.0))
                  (if (fx>= i n) s
                    (let ((ev (exp (- (f32vector-ref logits i) max-l))))
                      (f64vector-set! exps i ev) (lp (fx+ i 1) (fl+ s ev))))))
         (inv   (if (fl> sum-e 0.0) (fl/ 10000.0 sum-e) 0.0)))
    (let lp ((i 0) (wi 0) (wb -1) (rb -1))
      (if (fx>= i n)
        (values wi (fxmax 0 (fxmin 10000 wb)) (fxmax 0 (fxmin 10000 rb)))
        (let ((bp (inexact->exact (flround (fl* (f64vector-ref exps i) inv)))))
          (cond ((fx> bp wb) (lp (fx+ i 1) i bp wb))
                ((fx> bp rb) (lp (fx+ i 1) wi wb bp))
                (else        (lp (fx+ i 1) wi wb rb))))))))

(def (%safe-first-eos sess) => :fixnum
  (let ((raw (model-session-eos-ids sess))
        (vn  (model-session-vocab-size sess)))
    (let lp ((xs raw)) => :fixnum
      (if (null? xs)
        -1
        (let* ((id (:- (car xs) :fixnum))
               (tx (if (and (fx>= id 0) (fx< id vn))
                     (model-session-decode-tokens->string sess (list id))
                     "")))
          (if (or (fx< id 0) (string=? tx "\"")) (lp (cdr xs)) id))))))

;; Score `tok-list` (`2 <= |tok-list| <= 64`) in ONE fused wave advancing `in-toks` (`B >= 1`)
;; with `LM_HEAD_ARGMAX` tail-sliced to `lm_off = B - 1` (`lmB = 1`) and `mg_lmhead_shortlist`!
(def (%score-fused-shortlist-wave!
       prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
       (vocab : :fixnum) (in-toks : :list) (tok-list : :list) cert)
  (let* ((B    (length in-toks))
         (cnt  (length tok-list))
         (v-sh (nd-shortlist-stride-padded-len cnt vocab)))
    (if (or (fx<= B 0) (fx> B +nd-max-fused-nodes+) (fx< b2 0) (fx<= nops 0)
            (fx<= v-sh 0) (fx< cnt 2) (fx>= (fx+ (gpu-prog-pos prog) B) (gpu-prog-max-seq prog)))
      (values #f -1 0 0)
      (let* ((sl-u32 (make-u32vector v-sh 0))
             (tok-v  (%list->s32 in-toks))
             (out-v  (make-s32vector B -1))
             (st4    (make-u32vector 4 0))
             (logits (make-f32vector cnt 0.0))
             (sl-buf (%nd-ensure-shortlist-buf! prog v-sh)))
        (if (fx< sl-buf 0)
          (values #f -1 0 0)
          (begin
            (let fill ((j 0) (xs tok-list))
              (when (pair? xs)
                (let ((tid (:- (car xs) :fixnum)) (base (fx* j 16)))
                  (do ((k 0 (fx+ k 1))) ((fx>= k 16))
                    (u32vector-set! sl-u32 (fx+ base k) tid)))
                (fill (fx+ j 1) (cdr xs))))
            (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
            (gpu-prog-ensure-batch-capacity! prog B)
            (let ((old-b (graph-tape-encoder-shortlist-buf-id tenc))
                  (old-l (graph-tape-encoder-shortlist-len tenc))
                  (fpl   (fx- B 1)))
              (dynamic-wind
                (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
                (lambda ()
                  (let* ((run-fn
                           (lambda ()
                             (parameterize ((current-fused-prefill-spine-row (if (fx> fpl 0) fpl -1)))
                               (let* ((pos0 (:- (gpu-prog-pos prog) :fixnum))
                                      (r0   (gpu-prog-begin-wave! prog tok-v B 0 #f))
                                      (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops B pos0 1 0) -1))
                                      (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                                 (gpu-prog-release-tickets! prog)
                                 (if (fx= r1 0) (gpu-prog-end-wave! prog B 1 0 out-v st4) -1)))))
                         (rc (if (eq? cert ZeroUlpExactCert.)
                               (with-six-law-oopp-context
                                 run-fn
                                 verify-track: +six-law-track-flat-strict-zero-ulp+
                                 capturing-emmu-slab?: #t)
                               (run-fn))))
                    (if (or (not (fx= rc 0)) (fx> (u32vector-ref st4 0) 0))
                      (values #f -1 0 0)
                      (begin
                        (gpu-prog-read-f32! prog b2 0 logits cnt)
                        (let-values (((wi wb rb) (%logits->winner-bp logits cnt)))
                          (values #t (:- (list-ref tok-list wi) :fixnum) wb (fxmax 0 (fx- wb rb))))))))
                (lambda () (graph-tape-set-shortlist! tenc old-b old-l))))))))))

;; Execute `ND-1c` Closed-Set `K = 0` No-Decode over a mounted `KONTGAR1` focal causal cut.
(def (nd-execute-closed-set-collapse!
       (drv : epistemic-chat-driver)
       (q-toks : :list)
       (candidate-strings : :list)
       (stale-in-cut : :fixnum)
       (cut-admitted? : :boolean)
       cert
       max-risk-mnats: (max-risk-mnats : :fixnum := +nd-max-risk-lcb-mnats+)) => nd-closed-set-result
  (let* ((t0    (%now-ms))
         (sess  (epistemic-chat-driver-sess drv))
         (prog  (model-session-graph sess))
         (tenc  (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
         (vocab (model-session-vocab-size sess))
         (nops  (:- (gpu-prog-op-count prog) :fixnum))
         (b2    (%find-lmhead-blk-val-buf prog))
         (eos   (%safe-first-eos sess))
         (cands (map (lambda (s) (cons s (model-session-encode-text sess s))) candidate-strings))
         (nc    (length cands))
         (hpfx? (%has-strict-prefix? (map cdr cands)))
         (eos?  (fx>= eos 0))
         (act0  (nd-closed-set-action nc 1 0 max-risk-mnats stale-in-cut cut-admitted? hpfx? eos?)))
    (cond
      ((fx= act0 +nd-action-fano-escape+)
       (make-nd-closed-set-result #f act0 'fano-escape-precheck "" '() 0 0 0 0 0 (flmax 0.0 (fl- (%now-ms) t0))))
      ((fx= act0 +nd-action-zero-gpu-ff+)
       (let ((w (car cands)))
         (make-nd-closed-set-result #t act0 'zero-gpu-fastforward (car w) (cdr w) 0 0 0 10000 10000
                                    (flmax 0.0 (fl- (%now-ms) t0)))))
      (else
       (let hop-lp ((alive cands) (in-toks q-toks) (hop 0) (waves 0) (acc-r 0) (mwb 10000) (mmb 10000))
         (cond
           ((null? alive)
            (make-nd-closed-set-result #f +nd-action-fano-escape+ 'empty-alive "" '() hop waves acc-r 0 0
                                       (flmax 0.0 (fl- (%now-ms) t0))))
           ((null? (cdr alive))
            (let* ((w (car alive))
                   (act-fin (nd-closed-set-action nc (fxmax 1 hop) acc-r max-risk-mnats stale-in-cut cut-admitted? hpfx? eos?)))
              (if (fx= act-fin +nd-action-fano-escape+)
                (make-nd-closed-set-result #f act-fin 'fano-risk-exceeded "" '() hop waves acc-r mwb mmb
                                           (flmax 0.0 (fl- (%now-ms) t0)))
                (make-nd-closed-set-result #t +nd-action-shortlist-collapse+ 'closed-set-shortlist-collapsed
                                           (car w) (model-session-encode-text sess (car w))
                                           hop waves acc-r mwb mmb (flmax 0.0 (fl- (%now-ms) t0))))))
           ((fx>= hop +nd-max-trie-hops+)
            (make-nd-closed-set-result #f +nd-action-fano-escape+ 'max-hops-exceeded "" '() hop waves acc-r mwb mmb
                                       (flmax 0.0 (fl- (%now-ms) t0))))
           (else
            (let* ((pfx    (%lists-common-prefix (map cdr alive)))
                   (plen   (length pfx))
                   (in1    (if (fx> plen 0) (append in-toks pfx) in-toks))
                   (alive1 (map (lambda (c) (cons (car c) (%drop-n (cdr c) plen))) alive))
                   (ftoks  (%dedup-fixnums
                             (map (lambda (c) (let ((r (cdr c))) (if (pair? r) (car r) eos))) alive1))))
              (if (fx< (length ftoks) 2)
                (let ((w (car alive1)))
                  (make-nd-closed-set-result #t +nd-action-shortlist-collapse+ 'closed-set-prefix-collapsed
                                             (car w) (model-session-encode-text sess (car w))
                                             hop waves acc-r mwb mmb (flmax 0.0 (fl- (%now-ms) t0))))
                ;; If `in1` exceeds 64 nodes, prefill the leading prefix delta so the final shortlist wave stays `<= 64`!
                (let* ((in-len (length in1))
                       (wave-in
                         (if (fx> in-len +nd-max-fused-nodes+)
                           (let* ((pref-n (fx- in-len 1))
                                  (pref   (%take-n in1 pref-n)))
                             (model-session-prefill-delta! sess (%list->s32 pref) (fx+ (gpu-prog-pos prog) pref-n))
                             (list (list-ref in1 pref-n)))
                           in1)))
                  (let-values (((ok? win-tid wb mb)
                                (%score-fused-shortlist-wave! prog tenc b2 nops vocab wave-in ftoks cert)))
                    (if (not ok?)
                      (make-nd-closed-set-result #f +nd-action-fano-escape+ 'shortlist-wave-failed "" '()
                                                 hop waves acc-r 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
                      (let* ((nr (fx+ acc-r (nd-prob-bp->risk-lcb-mnats wb)))
                             (act-h (nd-closed-set-action
                                      (length ftoks) (fx+ hop 1) nr max-risk-mnats stale-in-cut cut-admitted? hpfx? eos?)))
                        (if (fx= act-h +nd-action-fano-escape+)
                          (make-nd-closed-set-result #f act-h 'fano-risk-exceeded "" '()
                                                     (fx+ hop 1) (fx+ waves 1) nr (fxmin mwb wb) (fxmin mmb mb)
                                                     (flmax 0.0 (fl- (%now-ms) t0)))
                          (let ((next-alive
                                  (let filt ((xs alive1) (acc '()))
                                    (if (null? xs)
                                      (reverse acc)
                                      (let* ((c (car xs)) (rem (cdr c)) (ft (if (pair? rem) (car rem) eos)))
                                        (filt (cdr xs)
                                              (if (fx= ft win-tid)
                                                (cons (cons (car c) (if (pair? rem) (cdr rem) '())) acc)
                                                acc)))))))
                            (hop-lp next-alive (if (fx= win-tid eos) '() (list win-tid))
                                    (fx+ hop 1) (fx+ waves 1) nr (fxmin mwb wb) (fxmin mmb mb)))))))))))))))))

(def (%index-of-fixnum (xs : :list) (v : :fixnum)) => :fixnum
  (let lp ((cur xs) (i 0))
    (cond ((null? cur) -1)
          ((fx= (:- (car cur) :fixnum) v) i)
          (else (lp (cdr cur) (fx+ i 1))))))

;; `ND-3c`: Prefix-Shared Multi-Hole Closed-Set Shortlist Tree-Wave Coalescing!
;; Executes `M >= 2` independent closed-set holes over the same mounted `KONTGAR1` cut
;; in ONE single pure-Attn/MoE tree GPU wave (`0` cross-hole attention leakage, exact
;; `100%` spine floor on EVERY hole's spine row `sp_h`, additive risk `Σ R_h^LCB <= max-risk`).
;; Each element in `hole-items` is `#(hole-id q-toks candidate-strings)`.
;; Returns `(values coalesced? results-alist)` where `results-alist` is `((hole-id . nd-closed-set-result) ...)`.
(def (nd3-execute-coalesced-closed-set-batch!
       (drv : epistemic-chat-driver)
       (hole-items : :list)
       (stale-in-cut : :fixnum)
       (cut-admitted? : :boolean)
       cert
       max-risk-mnats: (max-risk-mnats : :fixnum := +nd-max-risk-lcb-mnats+))
  (let* ((t0       (%now-ms))
         (sess     (epistemic-chat-driver-sess drv))
         (prog     (model-session-graph sess))
         (tenc     (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
         (vocab    (model-session-vocab-size sess))
         (nops     (:- (gpu-prog-op-count prog) :fixnum))
         (b2       (%find-lmhead-blk-val-buf prog))
         (eos      (%safe-first-eos sess))
         (eos?     (fx>= eos 0))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (has-ple? (and (gpu-prog-has-ple? prog) #t))
         (pos0     (:- (gpu-prog-pos prog) :fixnum))
         (max-seq  (:- (gpu-prog-max-seq prog) :fixnum))
         (n-holes  (length hole-items)))
    (if (or (not cut-admitted?) (fx< n-holes 2) (fx< b2 0) (fx<= nops 0)
            has-rec? has-ple? (fx> stale-in-cut 0))
      (values #f '())
      ;; 1. Compute shared query token prefix `P` & per-hole distinguishing branches.
      (let* ((q-lists    (map (lambda (it) (:- (vector-ref it 1) :list)) hole-items))
             (shared-pfx (%lists-common-prefix q-lists))
             (p-len      (length shared-pfx))
             (prepared
               (map (lambda (it)
                      (let* ((hid   (:- (vector-ref it 0) :symbol))
                             (qtoks (:- (vector-ref it 1) :list))
                             (cstrs (:- (vector-ref it 2) :list))
                             (cands (map (lambda (s) (cons s (model-session-encode-text sess s))) cstrs))
                             (nc    (length cands))
                             (hpfx? (%has-strict-prefix? (map cdr cands)))
                             (cpfx  (%lists-common-prefix (map cdr cands)))
                             (clen  (length cpfx))
                             (al1   (map (lambda (c) (cons (car c) (%drop-n (cdr c) clen))) cands))
                             (ftoks (%dedup-fixnums
                                      (map (lambda (c) (let ((r (cdr c))) (if (pair? r) (car r) eos))) al1)))
                             (q-suf (%drop-n qtoks p-len))
                             (br    (if (fx> clen 0) (append q-suf cpfx) q-suf)))
                        (vector hid qtoks cstrs cands nc hpfx? al1 ftoks br)))
                    hole-items))
             (all-valid?
               (let lp ((xs prepared))
                 (or (null? xs)
                     (let* ((v   (car xs))
                            (nc  (:- (vector-ref v 4) :fixnum))
                            (hp? (vector-ref v 5))
                            (fts (:- (vector-ref v 7) :list))
                            (br  (:- (vector-ref v 8) :list)))
                       (and (fx>= nc 2) (fx<= nc +nd-max-shortlist-branch+)
                            (not (and hp? (not eos?)))
                            (fx>= (length fts) 2)
                            (fx>= (length br) 1)
                            (lp (cdr xs)))))))
             (sum-suf    (let lp ((xs prepared) (a 0))
                           (if (null? xs) a (lp (cdr xs) (fx+ a (length (:- (vector-ref (car xs) 8) :list)))))))
             (union-toks (%dedup-fixnums
                           (let lp ((xs prepared) (acc '()))
                             (if (null? xs) acc
                               (lp (cdr xs) (append acc (:- (vector-ref (car xs) 7) :list)))))))
             (cnt-u      (length union-toks))
             (v-sh       (nd-shortlist-stride-padded-len cnt-u vocab))
             (direct?    (and all-valid? (fx> v-sh 0)
                              (nd3-multi-closed-set-coalesce-admissible?
                                n-holes p-len sum-suf cnt-u pos0 max-seq stale-in-cut has-rec? has-ple?)))
             (preadv?    (and all-valid? (fx> v-sh 0) (not direct?)
                              (nd12-prefix-preadvance-coalesce-admissible?
                                n-holes p-len sum-suf cnt-u pos0 max-seq stale-in-cut has-rec? has-ple?)))
             (eff-pfx    (if preadv? (list (list-ref shared-pfx (fx- p-len 1))) shared-pfx))
             (eff-p-len  (if preadv? 1 p-len))
             (b-tot      (fx+ eff-p-len sum-suf))
             (eff-pos0   (if preadv? (fx+ pos0 (fx- p-len 1)) pos0)))
        (if (not (or direct? preadv?))
          (values #f '())
          ;; 2. Pack block-diagonal prefix-shared tree (`parent[start_h] = eff-p-len - 1`, `0` cross-hole leak!).
          ;; For `ND-12d` (`preadv?`), pre-advance `P[0 .. p-len - 2]` in 1 wave and root tree at `P[p-len - 1]`.
          (let* ((v-toks (make-s32vector b-tot 0))
                 (v-pars (make-s32vector b-tot -1))
                 (spines (make-s32vector n-holes 0))
                 (st     (make-emmu-kv-tree max-seq)))
            (let lp ((xs eff-pfx) (i 0))
              (when (pair? xs)
                (s32vector-set! v-toks i (:- (car xs) :fixnum))
                (s32vector-set! v-pars i (fx- i 1))
                (lp (cdr xs) (fx+ i 1))))
            (let lp ((xs prepared) (hi 0) (cur eff-p-len) (smask 0) (min-sp b-tot))
              (if (null? xs)
                (if (not (emmu-kv-stage-tree! st eff-pos0 v-toks v-pars b-tot #f #f #f))
                  (values #f '())
                  (let* ((lmB      (fx- b-tot min-sp))
                         (sl-u32   (make-u32vector v-sh 0))
                         (out-v    (make-s32vector b-tot -1))
                         (st4      (make-u32vector 4 0))
                         (all-lg   (make-f32vector (fx* lmB cnt-u) 0.0))
                         (sl-buf   (%nd-ensure-shortlist-buf! prog v-sh)))
                    (if (fx< sl-buf 0)
                      (values #f '())
                      (begin
                        (let fill ((j 0) (us union-toks))
                          (when (pair? us)
                            (let ((tid (:- (car us) :fixnum)) (base (fx* j 16)))
                              (do ((k 0 (fx+ k 1))) ((fx>= k 16))
                                (u32vector-set! sl-u32 (fx+ base k) tid)))
                            (fill (fx+ j 1) (cdr us))))
                        (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
                        (gpu-prog-ensure-batch-capacity! prog b-tot)
                        (let ((old-b (graph-tape-encoder-shortlist-buf-id tenc))
                              (old-l (graph-tape-encoder-shortlist-len tenc)))
                          (dynamic-wind
                            (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
                            (lambda ()
                              (let* ((run-fn
                                       (lambda ()
                                         (when preadv?
                                           (let ((head-toks (%take-n shared-pfx (fx- p-len 1))))
                                             (model-session-prefill-delta! sess (%list->s32 head-toks) eff-pos0)))
                                         (parameterize ((current-fused-prefill-spine-row min-sp)
                                                        (current-nd3-spine-mask smask))
                                           (let* ((r0 (gpu-prog-begin-wave!
                                                        prog (emmu-kv-tree-state-eff-tokens st)
                                                        b-tot 0 (emmu-kv-tree-state-plan-u8 st)))
                                                  (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops b-tot eff-pos0 1 0) -1))
                                                  (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                                             (gpu-prog-release-tickets! prog)
                                             (if (fx= r1 0) (gpu-prog-end-wave! prog b-tot 1 0 out-v st4) -1)))))
                                     (rc (if (eq? cert ZeroUlpExactCert.)
                                           (with-six-law-oopp-context
                                             run-fn
                                             verify-track: +six-law-track-flat-strict-zero-ulp+
                                             capturing-emmu-slab?: #t)
                                           (run-fn))))
                                (gpu-prog-set-pos! prog pos0)
                                (if (or (not (fx= rc 0)) (fx> (u32vector-ref st4 0) 0))
                                  (values #f '())
                                  (begin
                                    (gpu-prog-read-f32! prog b2 0 all-lg (fx* lmB cnt-u))
                                    (let* ((wave-ms (flmax 0.001 (fl- (%now-ms) t0)))
                                           (per-ms  (fl/ wave-ms (exact->inexact n-holes)))
                                           (eff-mr  (fxmin +nd-max-risk-lcb-mnats+ (fxmax 0 max-risk-mnats))))
                                      (let res-lp ((ps prepared) (hi2 0) (acc-r 0) (out-acc '()))
                                        (if (null? ps)
                                          (values #t (reverse out-acc))
                                          (let* ((pv    (car ps))
                                                 (hid   (:- (vector-ref pv 0) :symbol))
                                                 (qtoks (:- (vector-ref pv 1) :list))
                                                 (cstrs (:- (vector-ref pv 2) :list))
                                                 (al1   (:- (vector-ref pv 6) :list))
                                                 (fts   (:- (vector-ref pv 7) :list))
                                                 (n-f   (length fts))
                                                 (sp-h  (s32vector-ref spines hi2))
                                                 (rbase (fx* (fx- sp-h min-sp) cnt-u))
                                                 (h-lg  (make-f32vector n-f 0.0)))
                                            (let cp ((j 0) (fs fts))
                                              (when (pair? fs)
                                                (let ((ui (%index-of-fixnum union-toks (:- (car fs) :fixnum))))
                                                  (f32vector-set! h-lg j (if (fx>= ui 0) (f32vector-ref all-lg (fx+ rbase ui)) -1.0e30)))
                                                (cp (fx+ j 1) (cdr fs))))
                                            (let-values (((wi wb rb) (%logits->winner-bp h-lg n-f)))
                                              (let* ((win-tid (:- (list-ref fts wi) :fixnum))
                                                     (mb      (fxmax 0 (fx- wb rb)))
                                                     (r-h     (nd-prob-bp->risk-lcb-mnats wb))
                                                     (w-tag   (if (fx= hi2 0) (if preadv? 2 1) 0))
                                                     (next-al
                                                       (let filt ((cs al1) (fa '()))
                                                         (if (null? cs) (reverse fa)
                                                           (let* ((c (car cs)) (rem (cdr c))
                                                                  (ft (if (pair? rem) (car rem) eos)))
                                                             (filt (cdr cs)
                                                                   (if (fx= ft win-tid)
                                                                     (cons (cons (car c) (if (pair? rem) (cdr rem) '())) fa)
                                                                     fa)))))))
                                                (cond
                                                  ((fx> (fx+ acc-r r-h) eff-mr)
                                                   (res-lp (cdr ps) (fx+ hi2 1) acc-r
                                                           (cons (cons hid
                                                                   (make-nd-closed-set-result
                                                                     #f +nd-action-fano-escape+ 'fano-risk-exceeded
                                                                     "" '() 1 w-tag r-h wb mb per-ms))
                                                                 out-acc)))
                                                  ((and (pair? next-al) (null? (cdr next-al)))
                                                   (let ((w (car next-al)))
                                                     (res-lp (cdr ps) (fx+ hi2 1) (fx+ acc-r r-h)
                                                             (cons (cons hid
                                                                     (make-nd-closed-set-result
                                                                       #t +nd-action-shortlist-collapse+
                                                                       (if preadv? 'nd12-preadvance-coalesced-shortlist 'nd3-coalesced-tree-shortlist)
                                                                       (car w) (model-session-encode-text sess (car w))
                                                                       1 w-tag r-h wb mb per-ms))
                                                                   out-acc))))
                                                  (else
                                                   ;; Multi-hop trie fallback for this individual hole only!
                                                   (let* ((rem-r (fxmax 0 (fx- eff-mr acc-r)))
                                                          (solo  (nd-execute-closed-set-collapse!
                                                                   drv qtoks cstrs stale-in-cut #t cert max-risk-mnats: rem-r))
                                                          (nr    (if (nd-closed-set-result-collapsed? solo)
                                                                   (fx+ acc-r (nd-closed-set-result-sum-risk-mnats solo))
                                                                   acc-r)))
                                                     (gpu-prog-set-pos! prog pos0)
                                                     (res-lp (cdr ps) (fx+ hi2 1) nr (cons (cons hid solo) out-acc)))))))))))))))
                            (lambda () (gpu-prog-set-pos! prog pos0) (graph-tape-set-shortlist! tenc old-b old-l))))))))
                (let* ((pv (car xs))
                       (br (:- (vector-ref pv 8) :list))
                       (bl (length br))
                       (sp (fx+ cur (fx- bl 1))))
                  (let fill ((ys br) (k 0))
                    (when (pair? ys)
                      (let ((idx (fx+ cur k)))
                        (s32vector-set! v-toks idx (:- (car ys) :fixnum))
                        (s32vector-set! v-pars idx (if (fx= k 0) (fx- eff-p-len 1) (fx- idx 1))))
                      (fill (cdr ys) (fx+ k 1))))
                  (s32vector-set! spines hi sp)
                  (lp (cdr xs) (fx+ hi 1) (fx+ cur bl)
                      (bitwise-ior smask (arithmetic-shift 1 sp))
                      (fxmin min-sp sp)))))))))))
