;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 1 Deterministic Multi-Mode Sampling & Calibrated Logprobs Glue
;;; (`server/sampler-config.ss`):
;;;   Parses and validates OpenAI `temperature`, `top_p`, `top_k`, `seed`,
;;;   `repetition_penalty`, `logprobs`, and `top_logprobs`; invokes the portable
;;;   C11 0-ULP batch-invariant sampler (`c-kont-engine-sample-row-s32`) across
;;;   CPU, Metal, CUDA, ROCm, Vulkan, and Ascend backends; and formats standard
;;;   OpenAI `choices[0].logprobs` payloads.
;;; Strictly ZERO `Any` / `:t` types and ZERO Metal coupling.

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json)

(export (struct-out sampling-params)
        sampling-params-needs-host-sampler?
        validate-sampling-request
        parse-sampling-params
        build-logprob-entry-from-arrays
        sample-engine-batch-row!
        build-openai-logprobs-obj)

(defstruct sampling-params
  ((temperature        :- :flonum)
   (top-p              :- :flonum)
   (top-k              :- :fixnum)
   (repetition-penalty :- :flonum)
   (seed               :- :integer)
   (logprobs?          :- :boolean)
   (top-logprobs       :- :fixnum))
  final: #t)

(def (sampling-params-needs-host-sampler? (sp :? sampling-params))
  => :boolean
  (if (not sp)
    #f
    (using (p sp :- sampling-params)
      (or (fl> p.temperature 0.0)
          (fl> p.repetition-penalty 1.0)
          p.logprobs?))))

(def (validate-sampling-request obj)
  (if (not (hash-table? obj))
    #f
    (let ((temp (and (hash-key? obj "temperature") (hash-get obj "temperature")))
          (tp   (and (hash-key? obj "top_p") (hash-get obj "top_p")))
          (tk   (and (hash-key? obj "top_k") (hash-get obj "top_k")))
          (rp   (and (hash-key? obj "repetition_penalty") (hash-get obj "repetition_penalty")))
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
       ((and (hash-key? obj "top_k") (not (void? tk))
             (not (and (integer? tk) (exact? tk) (>= tk 0))))
        "invalid top_k: expected non-negative integer")
       ((and (hash-key? obj "repetition_penalty") (not (void? rp))
             (not (and (real? rp) (>= rp 1.0) (<= rp 2.0))))
        "invalid repetition_penalty: expected number in [1.0, 2.0]")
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

(def (parse-sampling-params obj (default-seed : :integer := 0))
  => sampling-params
  (let* ((t-raw  (json-get obj "temperature"))
         (tp-raw (json-get obj "top_p"))
         (tk-raw (json-get obj "top_k"))
         (rp-raw (json-get obj "repetition_penalty"))
         (sd-raw (json-get obj "seed"))
         (lp-raw (json-get obj "logprobs"))
         (tlp-raw (json-get obj "top_logprobs"))
         (temp (if (real? t-raw) (exact->inexact t-raw) 0.0))
         (top-p (if (real? tp-raw) (exact->inexact tp-raw) 1.0))
         (top-k (if (and (integer? tk-raw) (exact? tk-raw) (> tk-raw 0)) (inexact->exact tk-raw) 0))
         (rep-p (if (real? rp-raw) (exact->inexact rp-raw) 1.0))
         (seed (let ((s (if (and (integer? sd-raw) (exact? sd-raw)) sd-raw default-seed)))
                 (bitwise-and s #xffffffffffffffff)))
         (logprobs? (or (eq? lp-raw #t)
                        (and (integer? lp-raw) (> lp-raw 0))
                        (and (integer? tlp-raw) (> tlp-raw 0))))
         (top-lp (cond
                  ((and (integer? tlp-raw) (> tlp-raw 0)) (fxmin 20 (inexact->exact tlp-raw)))
                  ((and (integer? lp-raw) (> lp-raw 0))   (fxmin 20 (inexact->exact lp-raw)))
                  (else 0))))
    (make-sampling-params temp top-p top-k rep-p seed logprobs? top-lp)))

;; Reusable scheduler-thread scratch buffers (zero per-step heap allocations).
(def *sampler-hist-buf*    (make-s32vector 512 0))
(def *sampler-meta-f64*    (make-f64vector 2 0.0))
(def *sampler-top-ids*     (make-s32vector 20 0))
(def *sampler-top-lps*     (make-f64vector 20 0.0))

(def (%string->utf8-int-list (s : :string))
  => :list
  (let* ((bv (string->bytes s))
         (n (u8vector-length bv)))
    (let lp ((i (fx- n 1) :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx< i 0)
        acc
        (lp (fx- i 1) (cons (u8vector-ref bv i) acc))))))

;;; Build one OpenAI `choices[0].logprobs.content[i]` hash entry directly from
;;; reusable C11 output arrays at offset `top-off` (shared by both direct decode
;;; and ADR-0013 Stage 2 speculative co-execution waves).
(def (build-logprob-entry-from-arrays (tok : :foreign)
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

;;; Sample one decode row from `engine` using the portable C11 0-ULP sampler.
;;; Returns `(values token-id logprob-entry-or-#f)`.
(def (sample-engine-batch-row! (eng : :foreign)
                               (tok : :foreign)
                               (batch-idx : :fixnum)
                               (mask :? :foreign)
                               (rev-gen-ids : :list)
                               (sp : sampling-params)
                               (step : :fixnum))
  (using (p sp :- sampling-params)
    (let* ((hlen
            (if (fl> p.repetition-penalty 1.0)
              (let lp ((xs rev-gen-ids :- :list) (i 0 :- :fixnum))
                => :fixnum
                (if (or (null? xs) (fx>= i 512))
                  i
                  (begin
                    (s32vector-set! *sampler-hist-buf* i (:- (car xs) :fixnum))
                    (lp (cdr xs) (fx+ i 1)))))
              0))
           (top-n (if p.logprobs? p.top-logprobs 0))
           (nt (c-kont-engine-sample-row-s32
                 eng batch-idx mask *sampler-hist-buf* hlen
                 p.temperature p.top-p p.top-k p.repetition-penalty
                 p.seed step top-n
                 *sampler-meta-f64* *sampler-top-ids* *sampler-top-lps*)))
      (if (or (fx< nt 0) (not p.logprobs?))
        (values nt #f)
        (let ((chosen-lp (f64vector-ref *sampler-meta-f64* 0))
              (tcnt (inexact->exact (floor (f64vector-ref *sampler-meta-f64* 1)))))
          (values nt
                  (build-logprob-entry-from-arrays
                    tok nt chosen-lp tcnt *sampler-top-ids* *sampler-top-lps* 0)))))))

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
                 (t (or (json-get e "token") ""))
                 (lpv (or (json-get e "logprob") 0.0))
                 (tlist (or (json-get e "top_logprobs") '()))
                 (tmap (make-hash-table)))
            (for-each
              (lambda (te)
                (let ((tk (json-get te "token"))
                      (tl (json-get te "logprob")))
                  (when (and (string? tk) (real? tl))
                    (hash-put! tmap tk tl))))
              tlist)
            (lp (cdr xs) (cons t toks) (cons lpv lps) (cons tmap tops))))))))
