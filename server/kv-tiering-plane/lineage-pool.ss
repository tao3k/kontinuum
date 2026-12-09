;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Request Lineage Draft Pool (Phase H2 / K1), O(1) Incremental Token
;;; History Buffer (Phase I2), Speculative Phase Controller (Phase E2),
;;; Structural JSON Triggers, FNV-64 Logit Digest Chain, and Spec Option Parser.
;;;
;;; Extracted from `server/speculative-plane/spec-pipeline.ss` (cutting it from 883L -> ~570L) so
;;; lineage trajectory pooling, history caching, and spec controller state stay
;;; cleanly decoupled from the SMP post-worker and speculative decode loop.
;;; Re-exported transparently by `server/speculative-plane/spec-pipeline.ss`.
;;;
;;; Formal grounding:
;;;   - Quint Spec #12 (`lineage_trajectory_speculator.qnt`) & #15 (`streaming_lineage_pool`)
;;;   - Lean 4 Theorems 43--44, 52--53 (verified-only streaming publication & ProducerDigest salting)
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :tao3k/kontinuum/std/algorithms/lineage-pool
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-mix-u64 fnv64-mix-string)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/scheduler-plane/serve-types)

(export opt-hash-table?
        spec-phase-ctrl
        make-spec-phase-ctrl
        spec-phase-ctrl-eff-w
        spec-phase-ctrl-eff-w-set!
        spec-phase-ctrl-hit-streak
        spec-phase-ctrl-hit-streak-set!
        spec-phase-ctrl-had-throttle?
        spec-phase-ctrl-had-throttle?-set!
        spec-phase-ctrl-reentry-accepts
        spec-phase-ctrl-reentry-accepts-set!
        spec-phase-ctrl-phase-switches
        spec-phase-ctrl-phase-switches-set!
        spec-phase-ctrl-t1-ewma-ms
        spec-phase-ctrl-t1-ewma-ms-set!
        spec-phase-ctrl-tw-ewma-ms
        spec-phase-ctrl-tw-ewma-ms-set!
        get-or-init-spec-ctrl!
        take-spec-ctrl!
        structural-trigger-piece?
        hard-json-anchor-piece?
        cleanup-req-hist!
        get-req-history-s32!
        fnv64-chain
        parse-spec-options
        ensure-lineage-pool!
        clear-lineage-pool!
        lineage-pool-metrics
        mark-disable-lineage-draft!
        lineage-draft-disabled?
        cleanup-lineage-draft-flag!
        salt-lineage-key-with-producer
        req-lineage-key
        maybe-publish-stream-chunk!
        publish-req-trajectory!
        publish-recent-verified-slice!
        publish-prompt-gen-seam!)

(def (opt-hash-table? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

;; Phase E2 State-Version & Task-Phase Cost-Model Speculation Controller State.
;; Stored per-request outside `serve-types.ss` for O(1) lookup and exact cleanup.
(defstruct spec-phase-ctrl
  ((eff-w           :- :fixnum)
   (hit-streak      :- :fixnum)
   (had-throttle?   :- :boolean)
   (reentry-accepts :- :fixnum)
   (phase-switches  :- :fixnum)
   (t1-ewma-ms      :- :flonum)
   (tw-ewma-ms      :- :flonum))
  final: #t)

(def *spec-ctrl-mu* (make-mutex 'spec-phase-ctrl))
(def *spec-ctrl-tbl* (make-hash-table))

;; Phase H2 O(1) Bigram-Indexed Lineage-Shared Speculative Trajectory Pool
;; (Quint Spec #12 `lineage_trajectory_speculator.qnt` & Lean Thms 43-44).
;; RT-24: Lock-free atomic singleton box + mutex double-checked init (zero double-init leak).
(def *lineage-pool-mu*     (make-mutex 'lineage-pool-init))
(def *lineage-pool-box*    (make-atomic-box #f))
(def *no-lineage-draft-mu* (make-mutex 'no-lineage-draft))
(def *no-lineage-draft-tbl* (make-hash-table))

;; Phase I2 O(1) incremental cached token history buffer per request (eliminates O(plen) copy/step!).
(defstruct req-hist-buf
  ((buf :- :s32vector)
   (len :- :fixnum)
   (cap :- :fixnum))
  final: #t)

(def *req-hist-mu* (make-mutex 'req-hist-buf))
(def *req-hist-tbl* (make-hash-table))

(def (cleanup-req-hist! (rid : :string))
  => :void
  (mutex-lock! *req-hist-mu*)
  (hash-remove! *req-hist-tbl* rid)
  (mutex-unlock! *req-hist-mu*)
  (void))

(def (get-req-history-s32! (req : gen-req))
  (using (r req :- gen-req)
    (let* ((plen (vector-length r.pvec))
           (glen (length r.gen-ids))
           (tot (fx+ plen glen)))
      (mutex-lock! *req-hist-mu*)
      (let ((hb (hash-get *req-hist-tbl* r.id)))
        (mutex-unlock! *req-hist-mu*)
        (if (and hb
                 (not r.contract)
                 (using (h hb :- req-hist-buf)
                   (and (fx<= tot h.cap) (fx>= tot h.len))))
          (using (h hb :- req-hist-buf)
            (let ((delta (fx- tot h.len)))
              (when (fx> delta 0)
                (let fill ((xs r.gen-ids :- :list) (idx (fx- tot 1) :- :fixnum) (rem delta :- :fixnum))
                  (when (and (pair? xs) (fx> rem 0))
                    (s32vector-set! h.buf idx (car xs))
                    (fill (cdr xs) (fx- idx 1) (fx- rem 1))))
                (set! h.len tot)))
            (values h.buf tot))
          (let* ((cap (fxmax (fx+ plen r.max-tokens 32) (fx+ tot 32)))
                 (buf (make-s32vector cap 0)))
            (let lp1 ((i 0 :- :fixnum))
              (when (fx< i plen)
                (s32vector-set! buf i (vector-ref r.pvec i))
                (lp1 (fx+ i 1))))
            (let lp2 ((xs r.gen-ids :- :list) (idx (fx- tot 1) :- :fixnum))
              (when (pair? xs)
                (s32vector-set! buf idx (car xs))
                (lp2 (cdr xs) (fx- idx 1))))
            (let ((fresh (make-req-hist-buf buf tot cap)))
              (mutex-lock! *req-hist-mu*)
              (hash-put! *req-hist-tbl* r.id fresh)
              (mutex-unlock! *req-hist-mu*))
            (values buf tot)))))))

;; RT-24: Mutex-guarded cursor & streamed-lkey tables (eliminates SMP hash-table races
;; and allows exact eviction of uncommitted stream chunks on cancelled/timeout/oom).
(def *pool-pub-cursor-mu*  (make-mutex 'pool-pub-cursor))
(def *pool-pub-cursor-tbl* (make-hash-table))
(def *pool-pub-lkey-tbl*   (make-hash-table))
(def *pool-stream-chunks*  (make-atomic-fxbox 0))
(def +stream-pub-stride+   4)

(def (ensure-lineage-pool!)
  (or (atomic-box-ref *lineage-pool-box* (memory-order acquire))
      (begin
        (mutex-lock! *lineage-pool-mu*)
        (unwind-protect
          (or (atomic-box-ref *lineage-pool-box* (memory-order acquire))
              (let ((fresh (lineage-pool-create 32 4096)))
                (atomic-box-set! *lineage-pool-box* fresh (memory-order release))
                fresh))
          (mutex-unlock! *lineage-pool-mu*)))))

(def (clear-lineage-pool!)
  => :void
  (mutex-lock! *pool-pub-cursor-mu*)
  (unwind-protect
    (begin
      (set! *pool-pub-cursor-tbl* (make-hash-table))
      (set! *pool-pub-lkey-tbl* (make-hash-table)))
    (mutex-unlock! *pool-pub-cursor-mu*))
  (let ((p (atomic-box-ref *lineage-pool-box* (memory-order acquire))))
    (when p (lineage-pool-clear-all! p)))
  (void))

(def (lineage-pool-metrics)
  (let ((p (atomic-box-ref *lineage-pool-box* (memory-order acquire))))
    (hash ("hits" (if p (lineage-pool-hits p) 0))
          ("appends" (if p (lineage-pool-appends p) 0))
          ("active_lineages" (if p (lineage-pool-active-lineages p) 0))
          ("stream_chunks" (atomic-fxbox-ref *pool-stream-chunks* (memory-order acquire))))))

(def (mark-disable-lineage-draft! (rid : :string))
  => :void
  (mutex-lock! *no-lineage-draft-mu*)
  (hash-put! *no-lineage-draft-tbl* rid #t)
  (mutex-unlock! *no-lineage-draft-mu*)
  (void))

(def (lineage-draft-disabled? (rid : :string))
  => :boolean
  (mutex-lock! *no-lineage-draft-mu*)
  (let ((v (if (hash-get *no-lineage-draft-tbl* rid) #t #f)))
    (mutex-unlock! *no-lineage-draft-mu*)
    v))

(def (cleanup-lineage-draft-flag! (rid : :string))
  => :void
  (mutex-lock! *no-lineage-draft-mu*)
  (hash-remove! *no-lineage-draft-tbl* rid)
  (mutex-unlock! *no-lineage-draft-mu*)
  (void))

;; Phase K1 (Lean Thm 53 & Quint Spec #15): salt lineage key with `ProducerDigest`
;; key via `Std.Ops` `HashOps.` so distinct producers / epochs never alias.
(def (salt-lineage-key-with-producer (base-key : :integer) (prod-key : :string))
  => :integer
  (let ((h (fnv64-mix-string (bitwise-and base-key #xffffffffffffffff) prod-key)))
    (if (> h 0) h 1)))

(def (req-lineage-key (req : gen-req))
  => :integer
  (using (r req :- gen-req)
    (cond
     ((or r.disable-sharing? (lineage-draft-disabled? r.id)) 0)
     ((> r.spine-hash 0)
      (salt-lineage-key-with-producer
        r.spine-hash
        (kv-scope-composite-scope-key r.gov)))
     ((> r.phash 0)
      ;; Stage XVII-1: On `tpb=64` models (`PTQ1_0` 27B), prompts `< 64` tokens have
      ;; `spine-hash == 0` yet carry a non-zero prompt hash `r.phash`. Salting `r.phash`
      ;; with `kv-scope-composite-scope-key` preserves strict 4-tuple tenant/producer
      ;; isolation while unlocking cross-request 0-ms Lineage sharing on short prompts.
      (salt-lineage-key-with-producer
        r.phash
        (kv-scope-composite-scope-key r.gov)))
     (else 0))))

;; Phase K1 (Lean Thm 52 & Quint Spec #15): cursor-tracked verified-only streaming
;; publication across M0..M3 with exact 1-token bigram seam overlap `[max(0, c-1), step)`.
(def (maybe-publish-stream-chunk! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids))
        (let* ((cur-step r.decode-step)
               (prev-pub
                (begin
                  (mutex-lock! *pool-pub-cursor-mu*)
                  (unwind-protect
                    (:- (or (hash-get *pool-pub-cursor-tbl* r.id) 0) :fixnum)
                    (mutex-unlock! *pool-pub-cursor-mu*)))))
          (when (fx>= (fx- cur-step prev-pub) +stream-pub-stride+)
            (let* ((start (if (fx> prev-pub 0) (fx- prev-pub 1) 0))
                   (n (fx- cur-step start)))
              (when (fx>= n 2)
                (let ((buf (make-s32vector n 0)))
                  (let fill ((xs r.gen-ids :- :list) (idx (fx- n 1) :- :fixnum))
                    (when (and (pair? xs) (fx>= idx 0))
                      (s32vector-set! buf idx (car xs))
                      (fill (cdr xs) (fx- idx 1))))
                  (lineage-pool-append! (ensure-lineage-pool!) lkey buf n 1)
                  (mutex-lock! *pool-pub-cursor-mu*)
                  (unwind-protect
                    (begin
                      (hash-put! *pool-pub-cursor-tbl* r.id cur-step)
                      (hash-put! *pool-pub-lkey-tbl* r.id lkey))
                    (mutex-unlock! *pool-pub-cursor-mu*))
                  (atomic-fxbox-fetch-add! *pool-stream-chunks* 1 (memory-order relaxed)))))))))
    (void)))

(def (publish-req-trajectory! (req : gen-req) (ordered-ids : :list) (reason : :symbol))
  => :void
  (using (r req :- gen-req)
    (let* ((lkey (req-lineage-key req))
           (streamed-lkey
            (begin
              (mutex-lock! *pool-pub-cursor-mu*)
              (unwind-protect
                (let ((sk (hash-get *pool-pub-lkey-tbl* r.id)))
                  (hash-remove! *pool-pub-cursor-tbl* r.id)
                  (hash-remove! *pool-pub-lkey-tbl* r.id)
                  sk)
                (mutex-unlock! *pool-pub-cursor-mu*))))
           (aborted? (if (memq reason '(cancelled timeout oom)) #t #f)))
      (cleanup-lineage-draft-flag! r.id)
      (cleanup-req-hist! r.id)
      ;; RT-24b: Evict uncommitted mid-stream chunks on cancelled/timeout/oom abort!
      (when (and aborted? (integer? streamed-lkey) (> streamed-lkey 0))
        (let ((p (atomic-box-ref *lineage-pool-box* (memory-order acquire))))
          (when p (lineage-pool-evict! p streamed-lkey))))
      (when (and (> lkey 0)
                 (not r.contract)
                 (not aborted?)
                 (pair? ordered-ids))
        ;; Stage XIX: Publish ONE unbroken contiguous trajectory (`[prompt_tail(<=6), gen_ids]`,
        ;; capped at the last 1024 generated tokens to respect the 4096-token ring) with ZERO
        ;; internal `-1` separators so `W -> 7/15` AMX tile-filling Lineage hits full spans.
        (let* ((n-tot   (length ordered-ids))
               (cap-gen 1024)
               (full?   (fx<= n-tot cap-gen))
               (n-ptail (if (and full? (vector? r.pvec) (fx> r.plen 0))
                          (fxmin 6 (fxmin r.plen (vector-length r.pvec)))
                          0))
               (p-start (if (fx> n-ptail 0) (fx- r.plen n-ptail) 0))
               (g-skip  (if full? 0 (fx- n-tot cap-gen)))
               (n-gen   (if full? n-tot cap-gen))
               (span-n  (fx+ n-ptail n-gen)))
          (when (fx>= span-n 2)
            (let* ((gen-src (if (fx= g-skip 0)
                              ordered-ids
                              (let drop ((xs ordered-ids :- :list) (k g-skip :- :fixnum))
                                => :list
                                (if (or (null? xs) (fx<= k 0)) xs (drop (cdr xs) (fx- k 1))))))
                   (buf (make-s32vector span-n 0)))
              (let fp ((i 0 :- :fixnum))
                (when (fx< i n-ptail)
                  (s32vector-set! buf i (:- (vector-ref r.pvec (fx+ p-start i)) :fixnum))
                  (fp (fx+ i 1))))
              (let fg ((xs gen-src :- :list) (i 0 :- :fixnum))
                (when (and (pair? xs) (fx< i n-gen))
                  (s32vector-set! buf (fx+ n-ptail i) (:- (car xs) :fixnum))
                  (fg (cdr xs) (fx+ i 1))))
              (lineage-pool-append! (ensure-lineage-pool!) lkey buf span-n 1))))))
    (void)))

(def (publish-recent-verified-slice! (req : gen-req) (max-k : :fixnum))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids) (fx> max-k 1))
        (let* ((take-rev
                (let lp ((xs r.gen-ids :- :list) (k max-k :- :fixnum) (acc '() :- :list))
                  => :list
                  (if (or (null? xs) (fx<= k 0))
                    acc
                    (lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))
               (n (length take-rev)))
          (when (fx>= n 2)
            (let ((buf (make-s32vector n 0)))
              (let fill ((xs take-rev :- :list) (i 0 :- :fixnum))
                (when (pair? xs)
                  (s32vector-set! buf i (car xs))
                  (fill (cdr xs) (fx+ i 1))))
              (lineage-pool-append! (ensure-lineage-pool!) lkey buf n 1))))))
    (void)))

;; Stage XVII-1 (ADR-0068): Publish the prompt-tail -> verified-generation seam
;; (`[pvec[plen-tail..plen), gen[0..max-gen)]`) so warm follow-up requests hit
;; 0-ms Priority-1 Lineage drafting immediately at Wave 1 Token #1.
(def (publish-prompt-gen-seam! (req : gen-req) (max-gen : :fixnum := 8))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids) (fx> r.plen 0) (fx> max-gen 0))
        (let* ((gen-fwd (reverse r.gen-ids))
               (n-gen   (fxmin max-gen (length gen-fwd)))
               (n-ptail (fxmin 4 r.plen))
               (p-start (fx- r.plen n-ptail))
               (n-tot   (fx+ n-ptail n-gen)))
          (when (fx>= n-tot 2)
            (let ((buf (make-s32vector n-tot 0)))
              (let fp ((i 0))
                (when (fx< i n-ptail)
                  (s32vector-set! buf i (:- (vector-ref r.pvec (fx+ p-start i)) :fixnum))
                  (fp (fx+ i 1))))
              (let fg ((xs gen-fwd :- :list) (i 0 :- :fixnum))
                (when (and (pair? xs) (fx< i n-gen))
                  (s32vector-set! buf (fx+ n-ptail i) (:- (car xs) :fixnum))
                  (fg (cdr xs) (fx+ i 1))))
              (lineage-pool-append! (ensure-lineage-pool!) lkey buf n-tot 1))))))
    (void)))

(def (get-or-init-spec-ctrl! (rid : :string) (init-w : :fixnum))
  => spec-phase-ctrl
  (mutex-lock! *spec-ctrl-mu*)
  (let ((existing (hash-get *spec-ctrl-tbl* rid)))
    (if existing
      (begin
        (mutex-unlock! *spec-ctrl-mu*)
        existing)
      (let ((created (make-spec-phase-ctrl (fxmax 2 (fxmin 6 init-w)) 0 #f 0 0 0.0 0.0)))
        (hash-put! *spec-ctrl-tbl* rid created)
        (mutex-unlock! *spec-ctrl-mu*)
        created))))

(def (take-spec-ctrl! (rid : :string))
  => (Maybe spec-phase-ctrl)
  (mutex-lock! *spec-ctrl-mu*)
  (let ((existing (hash-get *spec-ctrl-tbl* rid)))
    (when existing
      (hash-remove! *spec-ctrl-tbl* rid))
    (mutex-unlock! *spec-ctrl-mu*)
    existing))

(def (structural-trigger-piece? (piece : :string))
  => :boolean
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (if (fx>= i n)
        #f
        (let ((ch (string-ref piece i)))
          (if (or (char=? ch #\{) (char=? ch #\}) (char=? ch #\")
                  (char=? ch #\:) (char=? ch #\,) (char=? ch #\[)
                  (char=? ch #\]) (char=? ch #\=) (char=? ch #\newline)
                  (char=? ch #\#))
            #t
            (lp (fx+ i 1))))))))

(def (hard-json-anchor-piece? (piece : :string))
  => :boolean
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (if (fx>= i n)
        #f
        (let ((ch (string-ref piece i)))
          (if (or (char=? ch #\{) (char=? ch #\") (char=? ch #\:))
            #t
            (lp (fx+ i 1))))))))

;; Unsigned 64-bit FNV-1a chain mix across emitted per-token raw FP32 logit digests.
(def (fnv64-chain (acc : :integer) (val : :integer))
  => :integer
  (fnv64-mix-u64 acc val))

;; Extracts Step D / Phase G request options:
;;   (values spec-w spec-branches adaptive-cutoff verify-logits? disable-sharing?)
;; `spec-w`: 0..6 fixed window, -1 => Phase G "auto" mode selector, -2 => "ridge_cap".
(def (parse-spec-options (obj :~ hash-table?) (req-id :? :string))
  (when (and req-id (eq? (json-get obj "disable_lineage_draft") #t))
    (mark-disable-lineage-draft! req-id))
  (let* ((em-raw (json-get obj "execution_mode"))
         (sw-raw (or (json-get obj "speculative_w") (json-get obj "speculative_k")))
         (def-em (or (getenv "KONTINUUM_DEFAULT_SPEC_MODE" #f) "off"))
         (spec-w (cond
                  ((and (string? em-raw) (string=? em-raw "auto")) -1)
                  ((and (string? em-raw) (string=? em-raw "ridge_cap")) -2)
                  ((and (string? em-raw) (string=? em-raw "off")) 0)
                  ((and (string? sw-raw) (string=? sw-raw "auto")) -1)
                  ((and (real? sw-raw) (>= sw-raw 0)) (fxmin +spec-alloc-max-w+ (inexact->exact (floor sw-raw))))
                  ((string=? def-em "auto") -1)
                  ((string=? def-em "ridge_cap") -2)
                  (else 0)))
         (sb-raw (json-get obj "speculative_branches"))
         (spec-b (if (and (real? sb-raw) (> sb-raw 1)) (fxmin 4 (inexact->exact (floor sb-raw))) 1))
         (ac-raw (json-get obj "adaptive_cutoff_milli"))
         (ad-flag (eq? (json-get obj "adaptive_spec") #t))
         (adaptive-cut (cond
                        ((and (real? ac-raw) (> ac-raw 0)) (inexact->exact (floor ac-raw)))
                        (ad-flag 1350)
                        (else 0)))
         (verify-logits? (eq? (json-get obj "verify_logits_hash") #t))
         (disable-sharing? (eq? (json-get obj "disable_sharing") #t)))
    (values spec-w spec-b adaptive-cut verify-logits? disable-sharing?)))
