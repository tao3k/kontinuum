;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Deterministic Multi-Mode Sampling & Calibrated Logprobs
;;; (`runtime/decode/features/sampler-config/engine.ss`).
;;;
;;; Parses and validates OpenAI `temperature`, `top_p`, `min_p`, `top_k`,
;;; `repetition_penalty`, `presence_penalty`, `frequency_penalty`,
;;; `logit_bias`, `seed`, `logprobs`, and `top_logprobs`; invokes the portable
;;; 0-ULP batch-invariant sampler (`engine-sample-row-ex-s32`) across
;;; CPU, Metal, CUDA, ROCm, Vulkan, and Ascend backends; and formats standard
;;; OpenAI `choices[k].logprobs` payloads.

(import (only-in :tao3k/kontinuum/std/ops/byte-codec-ops string->utf8-byte-list)
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        "./types.ss")

(export (struct-out sampling-params)
        sampling-params-needs-host-sampler?
        sampling-params-needs-history?
        sampling-params-with-choice-seed
        validate-sampling-request
        parse-sampling-params
        build-logprob-entry-from-arrays
        sample-engine-batch-row!
        build-openai-logprobs-obj
        make-sampler-config-iface)

(def +max-logit-bias-entries+ 64)
(def +empty-bias-ids+  (make-s32vector 0 0))
(def +empty-bias-vals+ (make-f64vector 0 0.0))

(def (%sampler-json-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj key)))
      (if (void? v) #f v))
    #f))

(def (sampling-params-needs-history? (sp :? sampling-params))
  => :boolean
  (if (not sp)
    #f
    (using (p sp :- sampling-params)
      (or (fl> p.repetition-penalty 1.0)
          (not (fl= p.presence-penalty 0.0))
          (not (fl= p.frequency-penalty 0.0))))))

(def (sampling-params-needs-host-sampler? (sp :? sampling-params))
  => :boolean
  (if (not sp)
    #f
    (using (p sp :- sampling-params)
      (or (fl> p.temperature 0.0)
          (sampling-params-needs-history? p)
          (fx> p.bias-len 0)
          p.logprobs?))))

(def (sampling-params-with-choice-seed (sp : sampling-params) (choice-idx : :fixnum))
  => sampling-params
  (using (p sp :- sampling-params)
    (if (fx= choice-idx 0)
      p
      (let ((sub-seed (sampler-choice-seed p.seed choice-idx)))
        (make-sampling-params
          p.temperature p.top-p p.min-p p.top-k
          p.repetition-penalty p.presence-penalty p.frequency-penalty
          sub-seed p.logprobs? p.top-logprobs
          p.bias-ids p.bias-vals p.bias-len)))))

(def (%parse-nonneg-int-key (k : :string))
  => (Maybe :fixnum)
  (let ((n (string-length k)))
    (if (or (fx= n 0) (fx> n 9))
      #f
      (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
        (if (fx>= i n)
          acc
          (let ((c (char->integer (string-ref k i))))
            (if (and (fx>= c 48) (fx<= c 57))
              (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- c 48)))
              #f)))))))

(def (%validate-logit-bias lb)
  (cond
   ((or (not lb) (void? lb)) #f)
   ((not (hash-table? lb))
    "invalid logit_bias: expected JSON object mapping token_id strings to numbers in [-100, 100]")
   ((fx> (hash-length lb) +max-logit-bias-entries+)
    "invalid logit_bias: exceeds maximum 64 entries")
   (else
    (let ((err #f))
      (hash-for-each
        (lambda (k v)
          (unless err
            (cond
             ((not (and (string? k) (%parse-nonneg-int-key k)))
              (set! err "invalid logit_bias key: expected non-negative integer token_id string"))
             ((not (and (real? v) (>= v -100.0) (<= v 100.0)))
              (set! err "invalid logit_bias value: expected number in [-100.0, 100.0]")))))
        lb)
      err))))

(def (validate-sampling-request obj)
  (if (not (hash-table? obj))
    #f
    (let ((temp (and (hash-key? obj "temperature") (hash-get obj "temperature")))
          (tp   (and (hash-key? obj "top_p") (hash-get obj "top_p")))
          (mp   (and (hash-key? obj "min_p") (hash-get obj "min_p")))
          (tk   (and (hash-key? obj "top_k") (hash-get obj "top_k")))
          (rp   (and (hash-key? obj "repetition_penalty") (hash-get obj "repetition_penalty")))
          (pp   (and (hash-key? obj "presence_penalty") (hash-get obj "presence_penalty")))
          (fp   (and (hash-key? obj "frequency_penalty") (hash-get obj "frequency_penalty")))
          (lb   (and (hash-key? obj "logit_bias") (hash-get obj "logit_bias")))
          (sd   (and (hash-key? obj "seed") (hash-get obj "seed")))
          (lp   (and (hash-key? obj "logprobs") (hash-get obj "logprobs")))
          (tlp  (and (hash-key? obj "top_logprobs") (hash-get obj "top_logprobs"))))
      (cond
       ((and (hash-key? obj "temperature") (not (void? temp))
             (not (and (real? temp) (>= temp 0.0) (<= temp 2.0))))
        "invalid temperature: expected number in [0.0, 2.0]")
       ((and (hash-key? obj "top_p") (not (void? tp))
             (not (and (real? tp) (> tp 0.0) (<= tp 1.0))))
        "invalid top_p: expected number in (0.0, 1.0]")
       ((and (hash-key? obj "min_p") (not (void? mp))
             (not (and (real? mp) (>= mp 0.0) (<= mp 1.0))))
        "invalid min_p: expected number in [0.0, 1.0]")
       ((and (hash-key? obj "top_k") (not (void? tk))
             (not (and (integer? tk) (exact? tk) (>= tk 0))))
        "invalid top_k: expected non-negative integer")
       ((and (hash-key? obj "repetition_penalty") (not (void? rp))
             (not (and (real? rp) (>= rp 1.0) (<= rp 2.0))))
        "invalid repetition_penalty: expected number in [1.0, 2.0]")
       ((and (hash-key? obj "presence_penalty") (not (void? pp))
             (not (and (real? pp) (>= pp -2.0) (<= pp 2.0))))
        "invalid presence_penalty: expected number in [-2.0, 2.0]")
       ((and (hash-key? obj "frequency_penalty") (not (void? fp))
             (not (and (real? fp) (>= fp -2.0) (<= fp 2.0))))
        "invalid frequency_penalty: expected number in [-2.0, 2.0]")
       ((and (hash-key? obj "logit_bias") (%validate-logit-bias lb))
        (%validate-logit-bias lb))
       ((and (hash-key? obj "seed") (not (void? sd))
             (not (and (integer? sd) (exact? sd))))
        "invalid seed: expected exact integer")
       ((and (hash-key? obj "logprobs") (not (void? lp))
             (not (or (boolean? lp) (and (integer? lp) (exact? lp) (>= lp 0) (<= lp 20)))))
        "invalid logprobs: expected boolean or integer in [0, 20]")
       ((and (hash-key? obj "top_logprobs") (not (void? tlp))
             (not (and (integer? tlp) (exact? tlp) (>= tlp 0) (<= tlp 20))))
        "invalid top_logprobs: expected integer in [0, 20]")
       (else #f)))))

(def (%parse-logit-bias lb)
  (if (or (not (hash-table? lb)) (fx= (hash-length lb) 0))
    (values +empty-bias-ids+ +empty-bias-vals+ 0)
    (let* ((cap (fxmin +max-logit-bias-entries+ (hash-length lb)))
           (ids (make-s32vector cap 0))
           (vals (make-f64vector cap 0.0))
           (cnt 0))
      (hash-for-each
        (lambda (k v)
          (when (and (fx< cnt cap) (string? k) (real? v))
            (let ((tid (%parse-nonneg-int-key k)))
              (when tid
                (s32vector-set! ids cnt tid)
                (f64vector-set! vals cnt (exact->inexact v))
                (set! cnt (fx+ cnt 1))))))
        lb)
      (values ids vals cnt))))

(def (parse-sampling-params obj (default-seed : :integer := 0))
  => sampling-params
  (let* ((t-raw   (%sampler-json-get obj "temperature"))
         (tp-raw  (%sampler-json-get obj "top_p"))
         (mp-raw  (%sampler-json-get obj "min_p"))
         (tk-raw  (%sampler-json-get obj "top_k"))
         (rp-raw  (%sampler-json-get obj "repetition_penalty"))
         (pp-raw  (%sampler-json-get obj "presence_penalty"))
         (fp-raw  (%sampler-json-get obj "frequency_penalty"))
         (lb-raw  (%sampler-json-get obj "logit_bias"))
         (sd-raw  (%sampler-json-get obj "seed"))
         (lp-raw  (%sampler-json-get obj "logprobs"))
         (tlp-raw (%sampler-json-get obj "top_logprobs"))
         (temp (if (real? t-raw) (exact->inexact t-raw) 0.0))
         (top-p (if (real? tp-raw) (exact->inexact tp-raw) 1.0))
         (min-p (if (real? mp-raw) (exact->inexact mp-raw) 0.0))
         (top-k (if (and (integer? tk-raw) (exact? tk-raw) (> tk-raw 0)) (inexact->exact tk-raw) 0))
         (rep-p (if (real? rp-raw) (exact->inexact rp-raw) 1.0))
         (pres-p (if (real? pp-raw) (exact->inexact pp-raw) 0.0))
         (freq-p (if (real? fp-raw) (exact->inexact fp-raw) 0.0))
         (seed (let ((s (if (and (integer? sd-raw) (exact? sd-raw)) sd-raw default-seed)))
                 (bitwise-and s #xffffffffffffffff)))
         (logprobs? (or (eq? lp-raw #t)
                        (and (integer? lp-raw) (> lp-raw 0))
                        (and (integer? tlp-raw) (> tlp-raw 0))))
         (top-lp (cond
                  ((and (integer? tlp-raw) (> tlp-raw 0)) (fxmin 20 (inexact->exact tlp-raw)))
                  ((and (integer? lp-raw) (> lp-raw 0))   (fxmin 20 (inexact->exact lp-raw)))
                  (else 0))))
    (let-values (((bids bvals blen) (%parse-logit-bias lb-raw)))
      (make-sampling-params temp top-p min-p top-k rep-p pres-p freq-p
                            seed logprobs? top-lp bids bvals blen))))

;; Reusable scheduler-thread scratch buffers (zero per-step heap allocations).
(def *sampler-hist-buf*    (make-s32vector 512 0))
(def *sampler-fp64-buf*    (make-f64vector 6 0.0))
(def *sampler-meta-f64*    (make-f64vector 2 0.0))
(def *sampler-top-ids*     (make-s32vector 20 0))
(def *sampler-top-lps*     (make-f64vector 20 0.0))

(def (%string->utf8-int-list (s : :string)) => :list
  (string->utf8-byte-list s))

;;; Build one OpenAI `choices[k].logprobs.content[i]` hash entry directly from
;;; reusable output arrays at offset `top-off` (shared by direct decode and
;;; speculative co-execution waves).
(def (build-logprob-entry-from-arrays (tok : :t)
                                      (nt : :fixnum)
                                      (chosen-lp : :flonum)
                                      (top-cnt : :fixnum)
                                      (top-ids : :s32vector)
                                      (top-lps : :f64vector)
                                      (top-off : :fixnum := 0))
  (let* ((piece (c-kont-tok-decode-piece tok nt))
         (tops
          (let lp ((i (fx- top-cnt 1) :- :fixnum) (acc '() :- :list))
            => :list
            (if (fx< i 0)
              acc
              (let* ((idx (fx+ top-off i))
                     (tid (s32vector-ref top-ids idx))
                     (tlp (f64vector-ref top-lps idx))
                     (tp (c-kont-tok-decode-piece tok tid)))
                (lp (fx- i 1)
                    (cons (hash ("token" tp)
                                ("logprob" tlp)
                                ("bytes" (%string->utf8-int-list tp)))
                          acc)))))))
    (hash ("token" piece)
          ("logprob" chosen-lp)
          ("bytes" (%string->utf8-int-list piece))
          ("top_logprobs" tops))))

;;; Sample one decode row from `engine` using the portable 0-ULP sampler.
;;; Returns `(values token-id logprob-entry-or-#f)`.
(def (sample-engine-batch-row! (eng : :t)
                               (tok : :t)
                               (batch-idx : :fixnum)
                               (mask :? :t)
                               (rev-gen-ids : :list)
                               (sp : sampling-params)
                               (step : :fixnum))
  (using (p sp :- sampling-params)
    (let* ((hlen
            (if (sampling-params-needs-history? p)
              (let lp ((xs rev-gen-ids :- :list) (i 0 :- :fixnum))
                => :fixnum
                (if (or (null? xs) (fx>= i 512))
                  i
                  (begin
                    (s32vector-set! *sampler-hist-buf* i (:- (car xs) :fixnum))
                    (lp (cdr xs) (fx+ i 1)))))
              0))
           (top-n (if p.logprobs? p.top-logprobs -1)))
      (f64vector-set! *sampler-fp64-buf* 0 p.temperature)
      (f64vector-set! *sampler-fp64-buf* 1 p.top-p)
      (f64vector-set! *sampler-fp64-buf* 2 p.min-p)
      (f64vector-set! *sampler-fp64-buf* 3 p.repetition-penalty)
      (f64vector-set! *sampler-fp64-buf* 4 p.presence-penalty)
      (f64vector-set! *sampler-fp64-buf* 5 p.frequency-penalty)
      (let ((nt (engine-sample-row-ex-s32
                  eng batch-idx mask *sampler-hist-buf* hlen
                  *sampler-fp64-buf* p.top-k p.seed step top-n
                  p.bias-ids p.bias-vals p.bias-len
                  *sampler-meta-f64* *sampler-top-ids* *sampler-top-lps*)))
        (if (or (fx< nt 0) (not p.logprobs?))
          (values nt #f)
          (let ((chosen-lp (f64vector-ref *sampler-meta-f64* 0))
                (tcnt (inexact->exact (floor (f64vector-ref *sampler-meta-f64* 1)))))
            (values nt
                    (build-logprob-entry-from-arrays
                      tok nt chosen-lp tcnt *sampler-top-ids* *sampler-top-lps* 0))))))))

(def (build-openai-logprobs-obj (is-chat? : :boolean) (entries : :list))
  (if (null? entries)
    #f
    (if is-chat?
      (hash ("content" entries))
      (let lp ((xs entries :- :list) (toks '() :- :list) (lps '() :- :list) (tops '() :- :list))
        (if (null? xs)
          (hash ("tokens" (reverse toks))
                ("token_logprobs" (reverse lps))
                ("top_logprobs" (reverse tops)))
          (let* ((e (car xs))
                 (t (or (%sampler-json-get e "token") ""))
                 (lpv (or (%sampler-json-get e "logprob") 0.0))
                 (tlist (or (%sampler-json-get e "top_logprobs") '()))
                 (tmap (make-hash-table)))
            (for-each
              (lambda (te)
                (let ((tk (%sampler-json-get te "token"))
                      (tl (%sampler-json-get te "logprob")))
                  (when (and (string? tk) (real? tl))
                    (hash-put! tmap tk tl))))
              tlist)
            (lp (cdr xs) (cons t toks) (cons lpv lps) (cons tmap tops))))))))

;; Concrete `:std/interface` implementation for `SamplerConfigIface`.
(defstruct sampler-config-adapter () final: #t)

(defmethod {validate-request sampler-config-adapter}
  (lambda (_self obj)
    (validate-sampling-request obj)))

(defmethod {parse-params sampler-config-adapter}
  (lambda (_self obj (default-seed : :integer))
    (parse-sampling-params obj default-seed)))

(defmethod {needs-host-sampler? sampler-config-adapter}
  (lambda (_self (sp :? sampling-params))
    (sampling-params-needs-host-sampler? sp)))

(defmethod {needs-history? sampler-config-adapter}
  (lambda (_self (sp :? sampling-params))
    (sampling-params-needs-history? sp)))

(defmethod {with-choice-seed sampler-config-adapter}
  (lambda (_self (sp : sampling-params) (choice-idx : :fixnum))
    (sampling-params-with-choice-seed sp choice-idx)))

(defmethod {build-openai-logprobs sampler-config-adapter}
  (lambda (_self (is-chat? : :boolean) (entries : :list))
    (build-openai-logprobs-obj is-chat? entries)))

(def (make-sampler-config-iface)
  (SamplerConfigIface (make-sampler-config-adapter)))
