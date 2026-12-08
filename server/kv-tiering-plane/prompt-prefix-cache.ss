;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVII-2 (ADR-0068): Bounded O(1) COW Sub-Block Exact-Prompt Prefix Cache
;;; (`server/kv-tiering-plane/prompt-prefix-cache.ss`).
;;;
;;; Eliminates redundant 96-layer short-prompt prefill on `tpb=64` models
;;; (`Ternary-Bonsai-2.5-27B-PTQ1_0.gguf` + `Looped-Qwen3.8-27B T=3`) where
;;; prompts `< 64` tokens (or unaligned tails `plen % 64 != 0`) cannot enter the
;;; full-block `kont_radix_t` cache:
;;;   - Captures an immutable O(1) COW `kont_seq_fork` snapshot right at the end
;;;     of J2 fused final-token prefill (`pos = plen`), paired with the exact
;;;     0-ULP first generated token `first-tok`.
;;;   - Strictly keyed by `(scope-key, producer-key, phash, plen, loop-passes,
;;;     deterministic-gemm)` PLUS exact element-by-element token vector match
;;;     (ZERO hash-collision risk, ZERO cross-tenant/producer/mode aliasing).
;;;   - Decoupled-SSM headroom guard: only retains entries when `ssm_free >= 3`
;;;     (bounded `<= 2` entries; `<= 1` when `ssm_cap <= 7`).
;;;   - Guaranteed zero-leak teardown: wired into `sweep-expired-sessions!` on
;;;     both MemoryGovernor pressure reclaim and `SIGTERM` shutdown.
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/csrc/ffi-model-props
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/scheduler-plane/serve-types)

(export store-subblock-prompt-prefix!
        lookup-subblock-prompt-prefix!
        lookup-subblock-prefix-extension!
        sweep-subblock-prompt-cache!
        reset-subblock-prompt-cache-metrics!
        subblock-prompt-cache-metrics)

(def +subblock-ttl-ms+ 120000)

(defstruct subblock-prefix-entry
  ((key         :  :string)
   (scope-tag   :  :string)
   (pvec        :  :vector)
   (plen        :  :fixnum)
   (first-tok   :  :fixnum)
   (seq         :? :t)
   (last-hit-ms :- :integer))
  final: #t
  id: tao3k/kontinuum#subblock-prefix-entry)

(def %sb-cache       (make-hash-table))
(def %sb-hits        (make-atomic-fxbox 0))
(def %sb-stores      (make-atomic-fxbox 0))
(def %sb-evictions   (make-atomic-fxbox 0))
(def %sb-saved-toks  (make-atomic-fxbox 0))

(def (reset-subblock-prompt-cache-metrics!) => :void
  (atomic-fxbox-set! %sb-hits 0 (memory-order release))
  (atomic-fxbox-set! %sb-stores 0 (memory-order release))
  (atomic-fxbox-set! %sb-evictions 0 (memory-order release))
  (atomic-fxbox-set! %sb-saved-toks 0 (memory-order release))
  (void))

(def (%subblock-req-eligible? (req : gen-req)) => :boolean
  (using (r req :- gen-req)
    (and (not r.disable-sharing?)
         (not r.contract)
         (not r.dfa)
         (not r.bitset)
         (not (req-needs-host-sampler? r))
         (null? r.stop-seqs)
         (not r.verify-logits?)
         (fx>= r.plen 2))))

(def (%subblock-scope-tag (st : server-state) (req : gen-req)) => :string
  (using ((s st :- server-state)
          (r req :- gen-req))
    (string-append
      (kv-scope-composite-scope-key r.gov) "|"
      r.producer-key "|"
      (number->string (c-kont-model-loop-passes s.model)) "|"
      (number->string s.deterministic-gemm))))

(def (%subblock-cache-key (st : server-state) (req : gen-req)) => :string
  (using ((s st :- server-state)
          (r req :- gen-req))
    (string-append
      (kv-scope-composite-scope-key r.gov) "|"
      r.producer-key "|"
      (number->string r.phash) "|"
      (number->string r.plen) "|"
      (number->string (c-kont-model-loop-passes s.model)) "|"
      (number->string s.deterministic-gemm))))

(def (%pvec-prefix-equal? (prefix : :vector) (full : :vector) (n : :fixnum)) => :boolean
  (if (or (fx< (vector-length prefix) n)
          (fx< (vector-length full) n))
    #f
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (cond
       ((fx>= i n) #t)
       ((fx= (:- (vector-ref prefix i) :fixnum) (:- (vector-ref full i) :fixnum))
        (lp (fx+ i 1)))
       (else #f)))))

(def (%pvec-exact-equal? (a : :vector) (b : :vector) (n : :fixnum)) => :boolean
  (if (or (not (fx= (vector-length a) n))
          (not (fx= (vector-length b) n)))
    #f
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (cond
       ((fx>= i n) #t)
       ((fx= (:- (vector-ref a i) :fixnum) (:- (vector-ref b i) :fixnum))
        (lp (fx+ i 1)))
       (else #f)))))

(def (%evict-oldest-subblock-entry!) => :void
  (let ((oldest-k #f)
        (oldest-e #f)
        (oldest-t 0))
    (hash-for-each
      (lambda (k (e :- subblock-prefix-entry))
        (when (or (not oldest-e) (< e.last-hit-ms oldest-t))
          (set! oldest-k k)
          (set! oldest-e e)
          (set! oldest-t e.last-hit-ms)))
      %sb-cache)
    (when (and oldest-k oldest-e)
      (using (oe oldest-e :- subblock-prefix-entry)
        (when oe.seq
          (emmu-seq-release-all! oe.seq)
          (set! oe.seq #f)))
      (hash-remove! %sb-cache oldest-k)
      (atomic-fxbox-fetch-add! %sb-evictions 1 (memory-order relaxed))))
  (void))

;;; Capture an immutable O(1) COW post-prefill snapshot right after J2 fused
;;; final-token prefill when `plen` is sub-block or unaligned to `tokens-per-block`.
(def (store-subblock-prompt-prefix! (st : server-state) (req : gen-req)
                                    (first-tok : :fixnum) (eos : :fixnum))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (unaligned? (or (fx< r.plen tpb)
                           (not (fx= (fxmodulo r.plen tpb) 0)))))
      (when (and unaligned?
                 (%subblock-req-eligible? r)
                 r.seq
                 (fx= r.prefill-pos r.plen)
                 (fx>= first-tok 0)
                 (not (fx= first-tok eos)))
        (let* ((ssm-dec? (fx= (c-kont-model-ssm-decoupled s.model) 1))
               (ssm-cap  (if ssm-dec? (emmu-arena-ssm-capacity s.arena) 0))
               (ssm-live (if ssm-dec? (emmu-arena-ssm-live-slots s.arena) 0))
               (ssm-free (fxmax 0 (fx- ssm-cap ssm-live)))
               (max-cap  (if (and ssm-dec? (fx<= ssm-cap 7)) 1 2))
               (key      (%subblock-cache-key s r))
               (existing (hash-get %sb-cache key)))
          (cond
           (existing
            (using (e existing :- subblock-prefix-entry)
              (set! e.last-hit-ms (now-ms))))
           ((or (not ssm-dec?) (fx>= ssm-free 3))
            (let trim ()
              (when (fx>= (hash-length %sb-cache) max-cap)
                (%evict-oldest-subblock-entry!)
                (trim)))
            (let ((forked (emmu-seq-fork r.seq)))
              (when forked
                (let ((pclone (make-vector r.plen 0)))
                  (let cp ((i 0))
                    (when (fx< i r.plen)
                      (vector-set! pclone i (vector-ref r.pvec i))
                      (cp (fx+ i 1))))
                  (hash-put! %sb-cache key
                    (subblock-prefix-entry key (%subblock-scope-tag s r) pclone r.plen first-tok forked (now-ms)))
                  (atomic-fxbox-fetch-add! %sb-stores 1 (memory-order relaxed))))))))))
    (void)))

;;; Stage XVIII: Longest strict prefix extension lookup (`e.plen < r.plen`) inside
;;; the bounded `%sb-cache` sharing the exact same single COW SSM slot, gated by
;;; strict 4-tuple scope + producer + loop-passes + determinism tag AND token equality.
;;; Returns `(values forked-seq matched-plen)` or `(values #f 0)`.
(def (lookup-subblock-prefix-extension! (st : server-state) (req : gen-req) (now : :integer))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (or r.disable-sharing? (fx= (hash-length %sb-cache) 0) (fx<= r.plen 2))
      (values #f 0)
      (let ((tag  (%subblock-scope-tag s r))
            (best #f)
            (blen 0))
        (hash-for-each
          (lambda (_k (e :- subblock-prefix-entry))
            (when (and e.seq
                       (fx> e.plen blen)
                       (fx< e.plen r.plen)
                       (string=? e.scope-tag tag)
                       (%pvec-prefix-equal? e.pvec r.pvec e.plen))
              (set! best e)
              (set! blen e.plen)))
          %sb-cache)
        (if best
          (using (be best :- subblock-prefix-entry)
            (let ((forked (emmu-seq-fork be.seq)))
              (if forked
                (begin
                  (set! be.last-hit-ms now)
                  (atomic-fxbox-fetch-add! %sb-hits 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! %sb-saved-toks blen (memory-order relaxed))
                  (values forked blen))
                (values #f 0))))
          (values #f 0))))))

;;; Lookup an exact-token sub-block post-prefill COW snapshot.
;;; Returns `(values forked-seq first-tok)` on hit, or `(values #f -1)` on miss.
(def (lookup-subblock-prompt-prefix! (st : server-state) (req : gen-req) (now : :integer))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (and (%subblock-req-eligible? r) (fx> r.max-tokens 1))
      (let* ((key   (%subblock-cache-key s r))
             (entry (hash-get %sb-cache key)))
        (if (and entry
                 (using (e entry :- subblock-prefix-entry)
                   (and e.seq
                        (fx= e.plen r.plen)
                        (%pvec-exact-equal? e.pvec r.pvec r.plen))))
          (using (e entry :- subblock-prefix-entry)
            (let ((forked (emmu-seq-fork e.seq)))
              (if forked
                (begin
                  (set! e.last-hit-ms now)
                  (atomic-fxbox-fetch-add! %sb-hits 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! %sb-saved-toks r.plen (memory-order relaxed))
                  (values forked e.first-tok))
                (values #f -1))))
          (values #f -1)))
      (values #f -1))))

;;; Release expired (or all when `force-all? = #t`) cached COW snapshots cleanly.
(def (sweep-subblock-prompt-cache! (force-all? : :boolean) (now : :integer)) => :void
  (let ((to-del '()))
    (hash-for-each
      (lambda (k (e :- subblock-prefix-entry))
        (when (or force-all? (>= (- now e.last-hit-ms) +subblock-ttl-ms+))
          (set! to-del (cons (cons k e) to-del))))
      %sb-cache)
    (for-each
      (lambda (pair)
        (let ((e (:- (cdr pair) subblock-prefix-entry)))
          (using (se e :- subblock-prefix-entry)
            (when se.seq
              (emmu-seq-release-all! se.seq)
              (set! se.seq #f))))
        (hash-remove! %sb-cache (car pair))
        (atomic-fxbox-fetch-add! %sb-evictions 1 (memory-order relaxed)))
      to-del))
  (void))

(def (subblock-prompt-cache-metrics)
  (hash ("entries" (hash-length %sb-cache))
        ("hits" (atomic-fxbox-ref %sb-hits (memory-order acquire)))
        ("stores" (atomic-fxbox-ref %sb-stores (memory-order acquire)))
        ("evictions" (atomic-fxbox-ref %sb-evictions (memory-order acquire)))
        ("saved_prefill_tokens" (atomic-fxbox-ref %sb-saved-toks (memory-order acquire)))))
