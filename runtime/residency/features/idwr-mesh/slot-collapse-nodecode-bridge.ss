;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-nodecode-bridge
;;; Feature:   Real-Silicon Tier 1/2 Frozen-Weight K=0 Closed-Set No-Decode
;;;            (`mg_lmhead_shortlist` Stride-16 Per-Option Exact Logit Extraction)
;;;            and Tier 3 `M-Cone Hole-DAG` Hybrid Skeleton + Closed-Hole +
;;;            Open-Span Micro-Decode Executor for Live `IDWR` Worker Streams.
;;;
;;; Architectural Properties:
;;;   - 100% frozen weights (ZERO external BERT router, ZERO fine-tuned schema head).
;;;   - `mg_lmhead_shortlist` reads ONLY `M * 16` LM-head rows instead of full vocab.
;;;   - Strictly ZERO C/FFI imports, ZERO raw mutexes, ZERO silent catches,
;;;     `unwind-protect` GPU buffer cleanup (`0 B` GPU leak).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-try-set-once!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
                 +ecc-max-closed-options+
                 +ecc-max-hole-dag-holes+
                 ecc-prob-bp->risk-lcb-mnats
                 ecc-closed-set-nodecode-admissible?
                 ecc-closed-set-dpi-certified?
                 ecc-hole-dag-partition-valid?
                 ecc-hole-dag-wave-savings-valid?
                 ecc-shortlist-stride-padded-len)
        (only-in :tao3k/kontinuum/runtime/decode/device-program
                 gpu-prog-op-count gpu-prog-pos gpu-prog-max-seq
                 gpu-prog-read-op gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-u32! gpu-prog-read-f32!
                 gpu-prog-wait-ticket!)
        (only-in :tao3k/kontinuum/runtime/decode/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!)
        (only-in :tao3k/kontinuum/runtime/decode/device-wave-actuator
                 make-metal-tape-encoder)
        (only-in :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
                 graph-tape-encoder
                 graph-tape-encoder-shortlist-buf-id
                 graph-tape-encoder-shortlist-len
                 graph-tape-set-shortlist!
                 graph-tape-submit-range!)
        :tao3k/kontinuum/runtime/decode/types
        :tao3k/kontinuum/runtime/decode/engine
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-vocab-size
                 model-session-encode-text
                 model-session-prefill-delta!
                 model-session-last-prompt-ids
                 model-session-decode-token->utf8!
                 model-session-eos-ids))

(export
  slot-collapse-strategy?
  slot-collapse-encode-nodecode-strategy
  slot-collapse-encode-holedag-strategy
  slot-collapse-parse-hole-template
  slot-collapse-score-options-locked!
  slot-collapse-run-stream!
  slot-collapse-fault-count
  reset-slot-collapse-fault-count!)

(def +mg-op-lm-head-argmax+ 20)
(def +unit-sep-char+   (integer->char 31))
(def +record-sep-char+ (integer->char 30))

(def *slot-collapse-faults* (make-atomic-fxbox 0))
(def (slot-collapse-fault-count) => :fixnum
  (atomic-fxbox-ref *slot-collapse-faults* (memory-order acquire)))
(def (reset-slot-collapse-fault-count!) => :void
  (atomic-fxbox-set! *slot-collapse-faults* 0 (memory-order release))
  (void))
(def (%record-collapse-fault! _e)
  (atomic-fxbox-fetch-add! *slot-collapse-faults* 1 (memory-order relaxed))
  (void))

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((np (string-length pfx)) (ns (string-length s)))
    (and (fx<= np ns) (string=? pfx (substring s 0 np)))))

(def (%split-char (s : :string) (ch : :char)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '())) => :list
      (cond
        ((fx>= i n) (reverse (cons (substring s start n) acc)))
        ((char=? (string-ref s i) ch)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
        (else (lp (fx+ i 1) start acc))))))

(def (%join-char (xs : :list) (ch : :char)) => :string
  (if (null? xs)
    ""
    (let ((sep (string ch)))
      (:- (let lp ((cur (cdr xs)) (acc (:- (car xs) :string)))
            (if (null? cur) acc (lp (cdr cur) (string-append acc sep (:- (car cur) :string)))))
          :string))))

(def (%str-index-from (s : :string) (needle : :string) (from : :fixnum))
  (let ((ns (string-length s)) (nn (string-length needle)))
    (if (or (fx<= nn 0) (fx> (fx+ from nn) ns))
      #f
      (let lp ((i from))
        (cond
          ((fx> (fx+ i nn) ns) #f)
          ((string=? (substring s i (fx+ i nn)) needle) i)
          (else (lp (fx+ i 1))))))))

(def (%parse-nonneg-int (s : :string) (default : :fixnum)) => :fixnum
  (let ((v (string->number s)))
    (if (and (fixnum? v) (fx>= v 0)) v default)))

(def (slot-collapse-strategy? strat-nm) => :boolean
  (and (string? strat-nm)
       (or (%str-prefix? "ecc-nodecode:" strat-nm)
           (%str-prefix? "ecc-holedag:" strat-nm))))

;; Encode Tier 1/2 closed-set No-Decode parameters onto strategy wire string:
;; `max-risk-mnats` (`<= 105` DPI envelope), `min-margin-bp`, `auto-esc?`, and options.
(def (slot-collapse-encode-nodecode-strategy (max-risk-mnats : :fixnum)
                                             (min-margin-bp : :fixnum)
                                             (auto-esc? : :boolean)
                                             (options : :list)) => :string
  (string-append "ecc-nodecode:"
                 (number->string (fxmax 0 (fxmin 105 max-risk-mnats))) ":"
                 (number->string (fxmax 0 (fxmin 10000 min-margin-bp))) ":"
                 (if auto-esc? "1" "0") ":"
                 (%join-char options +unit-sep-char+)))

;; Parse a `hole_template` string containing `{{enum:a|b|c}}` and `{{span}}` / `{{span:16}}`
;; into ordered segment descriptors:
;;   - `(list 'skeleton text)`
;;   - `(list 'closed options-list)`
;;   - `(list 'open max-toks stop-delim-char-or-empty)`
;; Returns `(values ok? segments n-skeleton n-closed n-open)`.
(def (slot-collapse-parse-hole-template (tmpl : :string))
  (let ((n (string-length tmpl)))
    (if (fx<= n 0)
      (values #f '() 0 0 0)
      (let lp ((pos 0) (segs '()) (ns 0) (nc 0) (no 0))
        (if (fx>= pos n)
          (let ((out (reverse segs)))
            (values (ecc-hole-dag-partition-valid? (length out) ns nc no 0)
                    out ns nc no))
          (let ((o-idx (%str-index-from tmpl "{{" pos)))
            (if (not o-idx)
              (let ((tail (substring tmpl pos n)))
                (lp n (if (fx> (string-length tail) 0)
                        (cons (list 'skeleton tail) segs) segs)
                    (if (fx> (string-length tail) 0) (fx+ ns 1) ns) nc no))
              (let ((c-idx (%str-index-from tmpl "}}" (fx+ o-idx 2))))
                (if (not c-idx)
                  (values #f '() 0 0 0)
                  (let* ((lit   (substring tmpl pos o-idx))
                         (segs1 (if (fx> (string-length lit) 0)
                                  (cons (list 'skeleton lit) segs) segs))
                         (ns1   (if (fx> (string-length lit) 0) (fx+ ns 1) ns))
                         (spec  (substring tmpl (fx+ o-idx 2) c-idx))
                         (nxt   (fx+ c-idx 2))
                         (delim (if (fx< nxt n) (string (string-ref tmpl nxt)) "")))
                    (cond
                      ((%str-prefix? "enum:" spec)
                       (let ((opts (%split-char (substring spec 5 (string-length spec)) #\|)))
                         (if (and (fx>= (length opts) 2)
                                  (fx<= (length opts) +ecc-max-closed-options+))
                           (lp nxt (cons (list 'closed opts) segs1) ns1 (fx+ nc 1) no)
                           (values #f '() 0 0 0))))
                      ((or (string=? spec "span") (%str-prefix? "span:" spec))
                       (let ((lim (if (fx> (string-length spec) 5)
                                    (fxmax 1 (fxmin 256 (%parse-nonneg-int (substring spec 5 (string-length spec)) 24)))
                                    24)))
                         (lp nxt (cons (list 'open lim delim) segs1) ns1 nc (fx+ no 1))))
                      (else
                       (values #f '() 0 0 0)))))))))))))

;; Encode parsed Hole-DAG segments onto strategy wire string.
(def (slot-collapse-encode-holedag-strategy (max-risk-mnats : :fixnum)
                                            (min-margin-bp : :fixnum)
                                            (segments : :list)) => :string
  (let ((parts
         (map (lambda (seg)
                (case (car seg)
                  ((skeleton) (string-append "S:" (cadr seg)))
                  ((closed)   (string-append "C:" (%join-char (cadr seg) +unit-sep-char+)))
                  ((open)     (string-append "O:" (number->string (cadr seg)) ":" (caddr seg)))
                  (else       "S:")))
              segments)))
    (string-append "ecc-holedag:"
                   (number->string (fxmax 0 (fxmin 105 max-risk-mnats))) ":"
                   (number->string (fxmax 0 (fxmin 10000 min-margin-bp))) ":"
                   (%join-char parts +record-sep-char+))))

(def (%parse-nodecode-strategy (strat-nm : :string))
  (let* ((rest (substring strat-nm 13 (string-length strat-nm)))
         (c1   (%str-index-from rest ":" 0))
         (c2   (and c1 (%str-index-from rest ":" (fx+ c1 1))))
         (c3   (and c2 (%str-index-from rest ":" (fx+ c2 1)))))
    (if (not (and c1 c2 c3))
      (values #f 105 500 #f '())
      (let* ((mc   (%parse-nonneg-int (substring rest 0 c1) 105))
             (mm   (%parse-nonneg-int (substring rest (fx+ c1 1) c2) 500))
             (esc? (string=? (substring rest (fx+ c2 1) c3) "1"))
             (opts (%split-char (substring rest (fx+ c3 1) (string-length rest)) +unit-sep-char+)))
        (values (fx>= (length opts) 2) mc mm esc? opts)))))

(def (%parse-holedag-strategy (strat-nm : :string))
  (let* ((rest (substring strat-nm 12 (string-length strat-nm)))
         (c1   (%str-index-from rest ":" 0))
         (c2   (and c1 (%str-index-from rest ":" (fx+ c1 1)))))
    (if (not (and c1 c2))
      (values #f 105 500 '())
      (let* ((mc   (%parse-nonneg-int (substring rest 0 c1) 105))
             (mm   (%parse-nonneg-int (substring rest (fx+ c1 1) c2) 500))
             (raws (%split-char (substring rest (fx+ c2 1) (string-length rest)) +record-sep-char+))
             (segs
              (map (lambda (r)
                     (cond
                       ((%str-prefix? "S:" r) (list 'skeleton (substring r 2 (string-length r))))
                       ((%str-prefix? "C:" r) (list 'closed (%split-char (substring r 2 (string-length r)) +unit-sep-char+)))
                       ((%str-prefix? "O:" r)
                        (let* ((body (substring r 2 (string-length r)))
                               (ci   (%str-index-from body ":" 0)))
                          (if ci
                            (list 'open (%parse-nonneg-int (substring body 0 ci) 24)
                                  (substring body (fx+ ci 1) (string-length body)))
                            (list 'open 24 ""))))
                       (else (list 'skeleton ""))))
                   raws)))
        (values (pair? segs) mc mm segs)))))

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

(def (%list-common-prefix (a : :list) (b : :list)) => :list
  (let lp ((xs a) (ys b) (acc '())) => :list
    (if (and (pair? xs) (pair? ys) (fx= (car xs) (car ys)))
      (lp (cdr xs) (cdr ys) (cons (car xs) acc))
      (reverse acc))))

(def (%lists-common-prefix (xss : :list)) => :list
  (if (null? xss)
    '()
    (:- (let lp ((cur (cdr xss)) (pfx (car xss)))
          (if (or (null? cur) (null? pfx))
            pfx
            (lp (cdr cur) (%list-common-prefix pfx (car cur)))))
        :list)))

(def (%all-distinct-fixnums? (xs : :list)) => :boolean
  (let lp ((cur xs) (seen '())) => :boolean
    (cond
      ((null? cur) #t)
      ((memv (car cur) seen) #f)
      (else (lp (cdr cur) (cons (car cur) seen))))))

(def (%take-n (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '())) => :list
    (if (or (fx>= i k) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))))

(def (%drop-n (xs : :list) (k : :fixnum)) => :list
  (:- (let lp ((cur xs) (i 0))
        (if (or (fx>= i k) (null? cur)) cur (lp (cdr cur) (fx+ i 1))))
      :list))

;; Compute softmax basis points (`0..10000`) from exact GPU f32 logits.
;; Returns `(values winner-idx winner-bp runner-up-bp)`.
(def (%logits->softmax-bp (logits : :f32vector) (n : :fixnum))
  (let* ((max-l (let lp ((i 1) (m (f32vector-ref logits 0)))
                  (if (fx>= i n) m
                    (let ((v (f32vector-ref logits i)))
                      (lp (fx+ i 1) (if (> v m) v m))))))
         (exps  (make-f64vector n 0.0))
         (sum-e (let lp ((i 0) (s 0.0))
                  (if (fx>= i n) s
                    (let ((ev (exp (- (f32vector-ref logits i) max-l))))
                      (f64vector-set! exps i ev)
                      (lp (fx+ i 1) (+ s ev))))))
         (inv   (if (> sum-e 0.0) (/ 10000.0 sum-e) 0.0)))
    (let lp ((i 0) (wi 0) (wb -1) (rb -1))
      (if (fx>= i n)
        (values wi (fxmax 0 (fxmin 10000 wb)) (fxmax 0 (fxmin 10000 rb)))
        (let ((bp (inexact->exact (round (* (f64vector-ref exps i) inv)))))
          (cond
            ((fx> bp wb) (lp (fx+ i 1) i bp wb))
            ((fx> bp rb) (lp (fx+ i 1) wi wb bp))
            (else        (lp (fx+ i 1) wi wb rb))))))))

;; Execute ONE frozen-weight `mg_lmhead_shortlist` GPU forward pass (`K = 0` decode waves!)
;; scoring all `M` closed-set options over their exact distinguishing tokens.
;; Returns `(values ok? certified? winner-idx winner-bp margin-bp win-rem-toks)`.
(def (slot-collapse-score-options-locked! rt prog (tenc : graph-tape-encoder)
                                          (cur-tok : :fixnum)
                                          (options : :list)
                                          (temp-milli : :fixnum)
                                          (min-conf-bp : :fixnum)
                                          (min-margin-bp : :fixnum))
  (let* ((n-opts (length options))
         (vocab  (:- (model-session-vocab-size rt) :fixnum))
         (b2     (%find-lmhead-blk-val-buf prog))
         (nops   (:- (gpu-prog-op-count prog) :fixnum))
         (all-ne (let lp ((xs options))
                   (cond ((null? xs) #t)
                         ((and (string? (car xs)) (fx> (string-length (car xs)) 0)) (lp (cdr xs)))
                         (else #f))))
         (tokss  (if all-ne (map (lambda (o) (model-session-encode-text rt o)) options) '()))
         (pfx    (%lists-common-prefix tokss))
         (plen   (length pfx))
         (tails  (map (lambda (ts) (%drop-n ts plen)) tokss))
         (all-dt (and all-ne
                      (let lp ((ts tails))
                        (cond ((null? ts) #t)
                              ((and (pair? (car ts))
                                    (fx>= (caar ts) 0)
                                    (fx< (caar ts) vocab))
                               (lp (cdr ts)))
                              (else #f)))
                      (%all-distinct-fixnums? (map car tails))))
         (v-sh   (ecc-shortlist-stride-padded-len n-opts vocab)))
    (if (not (and (fx>= b2 0) (fx> nops 0) (fx> v-sh 0)
                  (ecc-closed-set-nodecode-admissible? n-opts temp-milli all-ne all-dt vocab)))
      (values #f #f 0 0 0 '())
      (let* ((dist-toks (map car tails))
             ;; Advance shared prefix into KV/GDN if options share prefix tokens.
             (feed-tok  (if (fx> plen 0)
                          (let ((pre (cons cur-tok (%take-n pfx (fx- plen 1)))))
                            (model-session-prefill-delta! rt pre)
                            (list-ref pfx (fx- plen 1)))
                          cur-tok))
             (sl-u32    (make-u32vector v-sh 0))
             (tok1      (make-s32vector 1 feed-tok))
             (out1      (make-s32vector 1 -1))
             (st4       (make-u32vector 4 0))
             (logits    (make-f32vector n-opts 0.0))
             (sl-buf    (gpu-prog-alloc-raw-buf! prog (fx* v-sh 4) 0)))
        (if (fx< sl-buf 0)
          (values #f #f 0 0 0 '())
          (begin
            (let fill-opt ((j 0) (ds dist-toks))
              (when (pair? ds)
                (let ((tid (car ds)) (base (fx* j 16)))
                  (do ((k 0 (fx+ k 1))) ((fx>= k 16))
                    (u32vector-set! sl-u32 (fx+ base k) tid)))
                (fill-opt (fx+ j 1) (cdr ds))))
            (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
            (let ((old-sl-b (graph-tape-encoder-shortlist-buf-id tenc))
                  (old-sl-l (graph-tape-encoder-shortlist-len tenc)))
              (unwind-protect
                (dynamic-wind
                  (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
                  (lambda ()
                    (let* ((pos0 (:- (gpu-prog-pos prog) :fixnum))
                           (r0   (gpu-prog-begin-wave! prog tok1 1 0 #f))
                           (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops 1 pos0 1 0) -1))
                           (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                           (r2   (if (fx= r1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
                      (if (not (fx= r2 0))
                        (values #f #f 0 0 0 '())
                        (begin
                          (gpu-prog-read-f32! prog b2 0 logits n-opts)
                          (let-values (((wi wb rb) (%logits->softmax-bp logits n-opts)))
                            (let* ((risk-mn (ecc-prob-bp->risk-lcb-mnats wb))
                                   (cert?   (ecc-closed-set-dpi-certified?
                                              wi n-opts wb rb risk-mn 0 min-conf-bp min-margin-bp)))
                              (values #t cert? wi wb (fxmax 0 (fx- wb rb))
                                      (list-ref tails wi))))))))
                  (lambda () (graph-tape-set-shortlist! tenc old-sl-b old-sl-l)))
                (gpu-prog-free-buf! prog sl-buf)))))))))

;; Run bounded Tier 4 open-span decode for a single `{{span:max-toks}}` hole,
;; stopping cleanly at EOS or the next skeleton's delimiter character.
;; Returns `(values emitted-toks-rev waves-used)`.
(def (%run-open-span-hole! rt bk (cur-tok : :fixnum) (max-toks : :fixnum)
                           (temp : :flonum) (seed : :fixnum) (delim : :string)
                           (emit-text-str! : :procedure) (flush-wave! : :procedure))
  (let* ((out-u8  (make-u8vector 256 0))
         (stop?   (make-atomic-box #f))
         (em-rev  (make-atomic-box '()))
         (dlen    (string-length delim))
         (strat   (resolve-decode-strategy "b1-baseline"))
         (eng     (make-decode-engine strat bk))
         (tel     (decode-engine-run!
                    eng cur-tok (model-session-last-prompt-ids rt)
                    max-toks temp seed
                    (lambda (tid)
                      (unless (atomic-box-ref stop?)
                        (let* ((plen (:- (model-session-decode-token->utf8! rt tid #f out-u8) :fixnum))
                               (txt  (if (fx> plen 0) (utf8->string (subu8vector out-u8 0 plen)) ""))
                               (dpos (and (fx> dlen 0) (%str-index-from txt delim 0))))
                          (cond
                            (dpos
                             (let ((head (substring txt 0 dpos)))
                               (when (fx> (string-length head) 0)
                                 (emit-text-str! head))
                               (atomic-box-try-set-once! stop? #t)))
                            (else
                             (atomic-box-update! em-rev (lambda (cur) (cons tid cur)))
                             (when (fx> (string-length txt) 0)
                               (emit-text-str! txt)))))))
                    flush-wave!
                    #f
                    (lambda () (atomic-box-ref stop?)))))
    (values (atomic-box-ref em-rev) (:- (decode-telemetry-waves tel) :fixnum))))

;; Execute Tier 1/2 (`ecc-nodecode:`) or Tier 3 (`ecc-holedag:`) real-silicon stream.
;; Returns the standard `tel-summary` vector consumed by `full-rt-worker-handle-stream!`:
;;   `#(emitted-toks gpu-decode-waves winner-prob-bp margin-bp certified-flag-100 elapsed-ms #f #f)`
(def (slot-collapse-run-stream! rt prog bk (strat-nm : :string)
                                (first-in-tok : :fixnum)
                                (max-toks : :fixnum)
                                (temp : :flonum) (seed : :fixnum)
                                (emit-text-str! : :procedure)
                                (emit-token! : :procedure)
                                (flush-wave! : :procedure))
  (let ((t0 (%now-ms))
        (tenc (make-metal-tape-encoder prog))
        (temp-milli (inexact->exact (round (* temp 1000.0)))))
    (with-catch
      (lambda (e)
        (%record-collapse-fault! e)
        (vector 0 0 0 0 0 (inexact->exact (round (- (%now-ms) t0))) #f #f))
      (lambda ()
        (cond
          ((%str-prefix? "ecc-nodecode:" strat-nm)
           (let-values (((ok-p? mc mm esc? opts) (%parse-nodecode-strategy strat-nm)))
             (if (not ok-p?)
               (vector 0 0 0 0 0 (inexact->exact (round (- (%now-ms) t0))) #f #f)
               (let-values (((ok-s? cert? wi wb mb _wt)
                             (slot-collapse-score-options-locked!
                               rt prog tenc first-in-tok opts temp-milli mc mm)))
                 (cond
                   ((and ok-s? (or cert? (not esc?)))
                    (let* ((win-str (list-ref opts wi))
                           (wtoks   (model-session-encode-text rt win-str)))
                      (emit-text-str! win-str)
                      (vector (fxmax 1 (length wtoks)) 0 wb mb (if cert? 100 0)
                              (inexact->exact (round (- (%now-ms) t0))) #f #f)))
                   (else
                    ;; Fail-closed zero-re-prefill Fano escape to Tier 4 autoregressive decode:
                    ;; `first-in-tok` was already consumed by the shortlist forward pass; emit
                    ;; the argmax candidate token `cur-t` before decoding its continuation so
                    ;; zero output bytes are dropped when the model emits EOS on step 1.
                    (let* ((fstrat (resolve-decode-strategy "tree-spec"))
                           (eng    (make-decode-engine fstrat bk))
                           (cur-t  (if (and ok-s? (pair? _wt)) (car _wt) first-in-tok))
                           (_em0   (when (and ok-s? (pair? _wt)) (emit-token! cur-t) (flush-wave!)))
                           (tel    (decode-engine-run!
                                     eng cur-t (model-session-last-prompt-ids rt)
                                     (fxmax 1 (fx- max-toks (if (and ok-s? (pair? _wt)) 1 0)))
                                     temp seed emit-token! flush-wave! #f #f)))
                      (vector (fx+ (decode-telemetry-tokens-emitted tel) (if (and ok-s? (pair? _wt)) 1 0))
                              (fxmax 1 (decode-telemetry-waves tel))
                              wb mb 0
                              (inexact->exact (round (- (%now-ms) t0))) #f #f))))))))
          ((%str-prefix? "ecc-holedag:" strat-nm)
           (let-values (((ok-h? mc mm segs) (%parse-holedag-strategy strat-nm)))
             (if (not ok-h?)
               (vector 0 0 0 0 0 (inexact->exact (round (- (%now-ms) t0))) #f #f)
               (let loop ((xs segs) (pending (list first-in-tok))
                          (tot-toks 0) (dec-waves 0) (min-wb 10000) (min-mb 10000) (all-cert? #t))
                 (if (null? xs)
                   (vector (fxmax 1 tot-toks) dec-waves
                           (if (fx= min-wb 10000) 0 min-wb)
                           (if (fx= min-mb 10000) 0 min-mb)
                           (if all-cert? 100 0)
                           (inexact->exact (round (- (%now-ms) t0))) #f #f)
                   (let* ((seg (car xs))
                          (has-later-hole?
                           (let chk ((ys (cdr xs)))
                             (cond ((null? ys) #f)
                                   ((not (eq? (caar ys) 'skeleton)) #t)
                                   (else (chk (cdr ys)))))))
                     (case (car seg)
                       ((skeleton)
                        (let ((lit (cadr seg)))
                          (emit-text-str! lit)
                          (let ((stoks (if has-later-hole? (model-session-encode-text rt lit) '())))
                            (loop (cdr xs) (append pending stoks)
                                  (fx+ tot-toks (fxmax 1 (fxquotient (fx+ (string-length lit) 3) 4)))
                                  dec-waves min-wb min-mb all-cert?))))
                       ((closed)
                        (let* ((opts  (cadr seg))
                               (plen  (length pending))
                               (cur-t (cond
                                        ((fx> plen 1)
                                         (model-session-prefill-delta! rt (%take-n pending (fx- plen 1)))
                                         (list-ref pending (fx- plen 1)))
                                        ((fx= plen 1) (car pending))
                                        (else first-in-tok))))
                          (let-values (((ok-s? cert? wi wb mb wtail)
                                        (slot-collapse-score-options-locked!
                                          rt prog tenc cur-t opts temp-milli mc mm)))
                            (let* ((win-str (list-ref opts (if ok-s? wi 0)))
                                   (next-p  (if (and has-later-hole? ok-s?) wtail
                                              (if has-later-hole? (model-session-encode-text rt win-str) '()))))
                              (emit-text-str! win-str)
                              (loop (cdr xs) next-p
                                    (fx+ tot-toks (fxmax 1 (length (model-session-encode-text rt win-str))))
                                    dec-waves
                                    (fxmin min-wb wb) (fxmin min-mb mb)
                                    (and all-cert? ok-s? cert?))))))
                       ((open)
                        (let* ((lim   (fxmin max-toks (cadr seg)))
                               (delim (caddr seg))
                               (plen  (length pending))
                               (cur-t (cond
                                        ((fx> plen 1)
                                         (model-session-prefill-delta! rt (%take-n pending (fx- plen 1)))
                                         (list-ref pending (fx- plen 1)))
                                        ((fx= plen 1) (car pending))
                                        (else first-in-tok))))
                          (let-values (((em-rev wvs)
                                        (%run-open-span-hole!
                                          rt bk cur-t lim temp seed delim emit-text-str! flush-wave!)))
                            (loop (cdr xs) '()
                                  (fx+ tot-toks (length em-rev))
                                  (fx+ dec-waves wvs)
                                  min-wb min-mb all-cert?))))
                       (else
                        (loop (cdr xs) pending tot-toks dec-waves min-wb min-mb all-cert?)))))))))
          (else
           (vector 0 0 0 0 0 (inexact->exact (round (- (%now-ms) t0))) #f #f)))))))
