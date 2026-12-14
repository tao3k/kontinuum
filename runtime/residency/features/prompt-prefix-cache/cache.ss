;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bounded O(1) COW Sub-Block Exact-Prompt Prefix Cache Backed by `Std.Cache`
;;; & `Std.Telemetry` (`runtime/residency/features/prompt-prefix-cache/cache.ss`).
;;;
;;; Eliminates redundant 96-layer short-prompt prefill on `tpb=64` models where
;;; prompts `< 64` tokens (or unaligned tails `plen % 64 != 0`) cannot enter the
;;; full-block radix cache:
;;;   - Backed by `Std.Cache` (`TtlFirstLruEvictionPolicy.` + deterministic
;;;     `on-evict!` releasing `emmu-seq-release-all!` on every eviction/sweep).
;;;   - Backed by `Std.Telemetry` (`SubblockPrefixCacheCollector.` + 128B
;;;     `still` metric slab for zero-GC `saved_prefill_tokens` tracking).
;;;
;;; Strictly ZERO server imports, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        "./types.ss"
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export store-subblock-prompt-prefix!
        lookup-subblock-prompt-prefix!
        lookup-subblock-prefix-extension!
        sweep-subblock-prompt-cache!
        reset-subblock-prompt-cache-metrics!
        subblock-prompt-cache-metrics
        subblock-prompt-cache-pressure-suppressions
        SubblockPrefixCacheCollector.
        (interface-out PromptPrefixCacheIface)
        make-prompt-prefix-cache-iface)

;; Monotonic wall-clock milliseconds for TTL-first eviction.
(def (%prefix-now-ms) => :integer
  (:- (inexact->exact (floor (* (:- (host-clock-now-s) :flonum) 1000.0))) :integer))

(def +subblock-ttl-ms+ +frg-subblock-ttl-normal-ms+)
(def *sb-pressure-suppressions* (make-atomic-fxbox 0))

(def (subblock-prompt-cache-pressure-suppressions) => :fixnum
  (atomic-fxbox-ref *sb-pressure-suppressions* (memory-order acquire)))

(defstruct subblock-prefix-entry
  ((key         :  :string)
   (scope-tag   :  :string)
   (pvec        :  :vector)
   (plen        :  :fixnum)
   (first-tok   :  :fixnum)
   (seq         :? :t))
  final: #t
  id: tao3k/kontinuum#subblock-prefix-entry)

(def (%release-subblock-entry! _k (ce : cache-entry)) => :void
  (let ((p (cache-entry-payload ce)))
    (when (subblock-prefix-entry? p)
      (using (se p :- subblock-prefix-entry)
        (when se.seq
          (emmu-seq-release-all! se.seq)
          (set! se.seq #f)))))
  (void))

;; `Std.Cache` bounded store with deterministic zero-leak COW sequence teardown.
(def %sb-cache-store
  (make-bounded-cache-store
    2
    policy: TtlFirstLruEvictionPolicy.
    name: 'subblock-prompt-prefix-cache
    default-ttl-ms: 0
    auto-evict?: #t
    on-evict!: %release-subblock-entry!))

;; `Std.Telemetry` compiled 128B `still` sink in SRFI-230 atomic-box (``, zero torn reset).
(def (%make-sb-saved-sink)
  (make-still-telemetry-sink 2 '(saved-prefill-tokens)))
(def %sb-saved-sink-box
  (make-atomic-box (%make-sb-saved-sink)))
(def (%sb-saved-sink)
  (atomic-box-ref %sb-saved-sink-box (memory-order acquire)))
(def +sb-saved-slot+
  (telemetry-sink-slot-index (%sb-saved-sink) 'saved-prefill-tokens))

;; Composable `Std.Telemetry` collector merging `Std.Cache` stats + saved tokens.
(.def (SubblockPrefixCacheCollector. self [CacheTelemetryCollector.])
  feature-name: 'subblock-prompt-prefix-cache
  implementation-name: 'std-cache-and-still-telemetry-subblock-prefix-cache
  cache-store: %sb-cache-store
  metric-prefix: "subblock_prefix_cache")

(.defmethod (telemetry-collect (c (prototype SubblockPrefixCacheCollector.)))
  (qualifier policy-append)
  (let-values (((cnt sum-v max-v last-v) (telemetry-sink-read-slot (%sb-saved-sink) +sb-saved-slot+)))
    (list (make-metric-entry 'subblock_prefix_cache_saved_prefill_tokens
                             (fxmax 0 cnt) (fxmax 0 sum-v) (fxmax 0 max-v) (fxmax 0 last-v)))))

(def (reset-subblock-prompt-cache-metrics!) => :void
  (cache-store-reset-stats! %sb-cache-store)
  (atomic-box-set! %sb-saved-sink-box (%make-sb-saved-sink) (memory-order release))
  (atomic-fxbox-set! *sb-pressure-suppressions* 0 (memory-order release))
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
        (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
          (let ((now (%prefix-now-ms)))
            (if (not (fabric-residency-subblock-store-admissible? adm? madm? plvl))
              ;; Suppress new HBM COW forks and actively sweep unpinned snapshots
              ;; under high pressure (`lvl >= 2`) or breaker OPEN!
              (begin
                (atomic-fxbox-fetch-add! *sb-pressure-suppressions* 1 (memory-order relaxed))
                (fabric-residency-governor-record-subblock-suppression!)
                (cache-store-sweep-expired! %sb-cache-store now #t idle-ttl-ms: 0))
              (let* ((ssm-dec? (fx= (c-kont-model-ssm-decoupled s.model) 1))
                     (ssm-cap  (if ssm-dec? (emmu-arena-ssm-capacity s.arena) 0))
                     (ssm-live (if ssm-dec? (emmu-arena-ssm-live-slots s.arena) 0))
                     (ssm-free (fxmax 0 (fx- ssm-cap ssm-live)))
                     (raw-cap  (if (and ssm-dec? (fx<= ssm-cap 7)) 1 2))
                     (max-cap  (fabric-residency-subblock-cap raw-cap adm? madm? plvl))
                     (key      (%subblock-cache-key s r))
                     (existing (cache-store-lookup-entry! %sb-cache-store key now)))
                (cond
                 (existing (void))
                 ((and (fx> max-cap 0)
                       (or (not ssm-dec?) (fx>= ssm-free 3)))
                  (let trim ((steps 0))
                    (when (and (fx< steps max-cap)
                               (fx>= (cache-store-live-count %sb-cache-store) max-cap))
                      ;; Bounded trim (M35d): halt immediately if 0 evictable victims exist (all pinned).
                      (when (fx> (cache-store-evict-lru! %sb-cache-store now 1) 0)
                        (trim (fx+ steps 1)))))
                  (let ((forked (emmu-seq-fork r.seq)))
                    (when forked
                      (let ((pclone (make-vector r.plen 0)))
                        (let cp ((i 0))
                          (when (fx< i r.plen)
                            (vector-set! pclone i (vector-ref r.pvec i))
                            (cp (fx+ i 1))))
                        (let ((tag (%subblock-scope-tag s r)))
                          (unless (cache-store-insert!
                                    %sb-cache-store key tag
                                    (subblock-prefix-entry key tag pclone r.plen first-tok forked)
                                    now 0 0 auto-evict?: #t)
                            (emmu-seq-release-all! forked))))))))))))))
    (void)))

;;; Longest strict prefix extension lookup (`e.plen < r.plen`) inside the
;;; bounded `Std.Cache` store, using atomic `cache-store-find-and-pin!` so
;;; `emmu-seq-fork` executes strictly under a live pin (`0` TOCTOU UAF, M35d).
(def (lookup-subblock-prefix-extension! (st : server-state) (req : gen-req) (now : :integer))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (or r.disable-sharing? (fx= (cache-store-live-count %sb-cache-store) 0) (fx<= r.plen 2))
      (values #f 0)
      (let* ((tag (%subblock-scope-tag s r))
             (pinned-ce
               (cache-store-find-and-pin!
                 %sb-cache-store
                 (lambda (_k ce)
                   (let ((p (cache-entry-payload ce)))
                     (if (subblock-prefix-entry? p)
                       (using (e p :- subblock-prefix-entry)
                         (if (and e.seq
                                  (fx< e.plen r.plen)
                                  (string=? e.scope-tag tag)
                                  (%pvec-prefix-equal? e.pvec r.pvec e.plen))
                           e.plen
                           0))
                       0)))
                 now)))
        (if (not pinned-ce)
          (values #f 0)
          (with-catch
            (lambda (ex)
              (cache-store-unpin-entry! %sb-cache-store pinned-ce)
              (raise ex))
            (lambda ()
              (let ((be (cache-entry-payload pinned-ce)))
                (if (subblock-prefix-entry? be)
                  (using (e be :- subblock-prefix-entry)
                    (let ((forked (and e.seq (emmu-seq-fork e.seq)))
                          (blen   e.plen))
                      (cache-store-unpin-entry! %sb-cache-store pinned-ce)
                      (if forked
                        (begin
                          (telemetry-sink-record-slot! (%sb-saved-sink) +sb-saved-slot+ blen)
                          (values forked blen))
                        (values #f 0))))
                  (begin
                    (cache-store-unpin-entry! %sb-cache-store pinned-ce)
                    (values #f 0)))))))))))

;;; Lookup an exact-token sub-block post-prefill COW snapshot using atomic
;;; `cache-store-lookup-and-pin!` so `emmu-seq-fork` cannot race eviction (M35d).
(def (lookup-subblock-prompt-prefix! (st : server-state) (req : gen-req) (now : :integer))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (and (%subblock-req-eligible? r) (fx> r.max-tokens 1))
      (let* ((key (%subblock-cache-key s r))
             (pinned-ce (cache-store-lookup-and-pin! %sb-cache-store key now)))
        (if (not pinned-ce)
          (values #f -1)
          (with-catch
            (lambda (ex)
              (cache-store-unpin-entry! %sb-cache-store pinned-ce)
              (raise ex))
            (lambda ()
              (let ((payload (cache-entry-payload pinned-ce)))
                (if (and (subblock-prefix-entry? payload)
                         (using (e payload :- subblock-prefix-entry)
                           (and e.seq
                                (fx= e.plen r.plen)
                                (%pvec-exact-equal? e.pvec r.pvec r.plen))))
                  (using (e payload :- subblock-prefix-entry)
                    (let ((forked (emmu-seq-fork e.seq))
                          (ftok   e.first-tok))
                      (cache-store-unpin-entry! %sb-cache-store pinned-ce)
                      (if forked
                        (begin
                          (telemetry-sink-record-slot! (%sb-saved-sink) +sb-saved-slot+ r.plen)
                          (values forked ftok))
                        (values #f -1))))
                  (begin
                    (cache-store-unpin-entry! %sb-cache-store pinned-ce)
                    (values #f -1))))))))
      (values #f -1))))

;;; Release expired (or all when `force-all? = #t` or breaker OPEN) cached COW snapshots cleanly.
(def (sweep-subblock-prompt-cache! (force-all? : :boolean) (now : :integer)) => :void
  (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
    (let* ((eff-ttl (fabric-residency-subblock-ttl-ms adm? madm? plvl))
           (eff-force? (or force-all? (fx<= eff-ttl 0))))
      (cache-store-sweep-expired! %sb-cache-store now eff-force? idle-ttl-ms: eff-ttl)))
  (void))

(def (subblock-prompt-cache-metrics)
  (let-values (((hits _misses inserts evictions _inv) (cache-store-read-stats %sb-cache-store))
               ((_cnt saved-sum _mx _lv) (telemetry-sink-read-slot (%sb-saved-sink) +sb-saved-slot+)))
    (hash ("entries" (cache-store-live-count %sb-cache-store))
          ("hits" hits)
          ("stores" inserts)
          ("evictions" evictions)
          ("pressure_suppressions" (subblock-prompt-cache-pressure-suppressions))
          ("saved_prefill_tokens" (fxmax 0 saved-sum)))))

(defstruct %prompt-prefix-cache-adapter () final: #t)

(defmethod {store! %prompt-prefix-cache-adapter}
  (lambda (_self st req first-tok eos) (store-subblock-prompt-prefix! st req first-tok eos)))
(defmethod {lookup! %prompt-prefix-cache-adapter}
  (lambda (_self st req now) (lookup-subblock-prompt-prefix! st req now)))
(defmethod {lookup-extension! %prompt-prefix-cache-adapter}
  (lambda (_self st req now) (lookup-subblock-prefix-extension! st req now)))
(defmethod {sweep! %prompt-prefix-cache-adapter}
  (lambda (_self force-all? now) (sweep-subblock-prompt-cache! force-all? now)))
(defmethod {metrics %prompt-prefix-cache-adapter}
  (lambda (_self) (subblock-prompt-cache-metrics)))

(def (make-prompt-prefix-cache-iface)
  (PromptPrefixCacheIface (make-%prompt-prefix-cache-adapter)))
