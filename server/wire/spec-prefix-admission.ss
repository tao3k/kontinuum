;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Server.SpeculativePlane.PrefixAdmission
;;; Feature: speculative-pipeline-vsync-lifecycle-closure
;;;
;;; Strict-prefix disk hydration (`start-pos < cached-toks < r.plen`),
;;; hierarchical stratum boundary extraction, session/spine/tail sweep, and
;;; canonical `gen-req` construction. Strictly ZERO `Any` / `:t`, ZERO FFI.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/virtual-prefix-cot-align
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects encode-to-vector)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/cache
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/broker)

(export spec-disk-prefix-admissible?
        spec-disk-overhydrate-rejects
        spec-prefix-pressure-suppressions
        spec-vpa-virtual-prefix-hits
        spec-vpa-body-toks-saved
        spec-vpa-skipped-think-toks
        spec-vpa-bpe-resync-hits
        spec-vpa-disk-spans-restored
        spec-vpa-record-req-meta!
        spec-vpa-take-req-meta-alist!
        spec-vpa-set-extra-delimiter-ids!
        spec-vpa-reset-metrics!
        sweep-expired-sessions!
        admit-req!
        extract-stratum-prefix-entries
        extract-chat-turn-prefix-entries
        build-gen-req)

(def %ascent-enqueue-seq (make-atomic-fxbox 0))
(def *disk-overhydrate-rejects* (make-atomic-fxbox 0))
(def *admit-pressure-suppressions* (make-atomic-fxbox 0))
(def *vpa-virtual-prefix-hits* (make-atomic-fxbox 0))
(def *vpa-body-toks-saved* (make-atomic-fxbox 0))
(def *vpa-skipped-think-toks* (make-atomic-fxbox 0))
(def *vpa-bpe-resync-hits* (make-atomic-fxbox 0))
(def *vpa-disk-spans-restored* (make-atomic-fxbox 0))
(def %vpa-req-meta-box (make-atomic-box '()))
(def %vpa-extra-delim-ids (make-atomic-box '()))

(def (spec-vpa-set-extra-delimiter-ids! (ids : :list)) => :void
  (atomic-box-set! %vpa-extra-delim-ids ids (memory-order release))
  (void))

(def (spec-vpa-virtual-prefix-hits) => :fixnum
  (:- (atomic-fxbox-ref *vpa-virtual-prefix-hits* (memory-order acquire)) :fixnum))

(def (spec-vpa-body-toks-saved) => :fixnum
  (:- (atomic-fxbox-ref *vpa-body-toks-saved* (memory-order acquire)) :fixnum))

(def (spec-vpa-skipped-think-toks) => :fixnum
  (:- (atomic-fxbox-ref *vpa-skipped-think-toks* (memory-order acquire)) :fixnum))

(def (spec-vpa-bpe-resync-hits) => :fixnum
  (:- (atomic-fxbox-ref *vpa-bpe-resync-hits* (memory-order acquire)) :fixnum))

(def (spec-vpa-disk-spans-restored) => :fixnum
  (:- (atomic-fxbox-ref *vpa-disk-spans-restored* (memory-order acquire)) :fixnum))

(def (spec-vpa-record-req-meta! (req-id : :string) (alist : :list)) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %vpa-req-meta-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((string=? (:- (caar xs) :string) req-id) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc))))))
           (nxt (cons (cons req-id alist) flt)))
      (unless (eq? (atomic-box-compare-and-swap!
                     %vpa-req-meta-box cur nxt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (void))

(def (spec-vpa-take-req-meta-alist! (req-id : :string)) => :list
  (let ((found '()))
    (let cas-lp ()
      (let* ((cur (atomic-box-ref %vpa-req-meta-box (memory-order acquire)))
             (hit #f)
             (flt (let lp ((xs cur) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((string=? (:- (caar xs) :string) req-id)
                           (set! hit (cdar xs))
                           (lp (cdr xs) acc))
                          (else (lp (cdr xs) (cons (car xs) acc)))))))
        (if (not hit)
          (set! found '())
          (if (eq? (atomic-box-compare-and-swap!
                     %vpa-req-meta-box cur flt (memory-order acquire-release))
                   cur)
            (set! found (:- hit :list))
            (cas-lp)))))
    (:- found :list)))

(def (spec-vpa-reset-metrics!) => :void
  (atomic-fxbox-set! *vpa-virtual-prefix-hits* 0 (memory-order release))
  (atomic-fxbox-set! *vpa-body-toks-saved* 0 (memory-order release))
  (atomic-fxbox-set! *vpa-skipped-think-toks* 0 (memory-order release))
  (atomic-fxbox-set! *vpa-bpe-resync-hits* 0 (memory-order release))
  (atomic-fxbox-set! *vpa-disk-spans-restored* 0 (memory-order release))
  (atomic-box-set! %vpa-req-meta-box '() (memory-order release))
  (atomic-box-set! %vpa-extra-delim-ids '() (memory-order release))
  (void))

(def (%collect-think-delimiter-ids tok)
  (let ((extra (:- (atomic-box-ref %vpa-extra-delim-ids (memory-order acquire)) :list)))
    (if (not tok)
      extra
      (let lp ((strs '("\n" "\n\n" " ")) (acc extra))
        (if (null? strs)
          (:- acc :list)
          (let ((v (with-catch (lambda (_e) #f)
                     (lambda () (encode-to-vector tok (car strs))))))
            (if (and (vector? v) (fx= (vector-length v) 1))
              (let ((id (:- (vector-ref v 0) :fixnum)))
                (lp (cdr strs) (if (memv id acc) acc (cons id acc))))
              (lp (cdr strs) acc))))))))

(def (spec-prefix-pressure-suppressions) => :fixnum
  (:- (atomic-fxbox-ref *admit-pressure-suppressions* (memory-order acquire)) :fixnum))

;; Strict-prefix disk hydration guard (`REQ-SPVL-4`):
;; Disk blocks are admissible strictly iff they advance past `start-pos` AND
;; preserve at least one final prompt token (`cached-toks < prompt-len`) so
;; final-step logits execute cleanly.
(def (spec-disk-prefix-admissible? (start-pos : :fixnum)
                                   (cached-toks : :fixnum)
                                   (prompt-len : :fixnum)) => :boolean
  (and (fx> cached-toks start-pos)
       (fx< cached-toks prompt-len)))

(def (spec-disk-overhydrate-rejects) => :fixnum
  (:- (atomic-fxbox-ref *disk-overhydrate-rejects* (memory-order acquire)) :fixnum))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean) (clear-lineage? : :boolean := #t)) => :void
  (using (s st :- server-state)
    (let ((now (now-ms)) (tbl s.session-seqs) (to-del '()))
      (hash-for-each (lambda (sid (entry :- pinned-session))
                       (when (or force-all? (>= now entry.expire-ms))
                         (set! to-del (cons (cons sid entry) to-del))))
                     tbl)
      (for-each (lambda (pair)
                  (when (pinned-session-seq (cdr pair))
                    (detach-seq-block-isolated-layout! (pinned-session-seq (cdr pair))))
                  (release-pinned-entry! s (cdr pair) #t)
                  (hash-remove! tbl (car pair)))
                to-del)
      (sweep-global-spines! s now force-all?)
      (sweep-subblock-prompt-cache! force-all? now)
      (when force-all?
        (fanout-post-clear-stream-tails!))
      (when (and force-all? clear-lineage?)
        (clear-lineage-pool!))
      (when (and (or force-all? (and (fx= (hash-length s.session-seqs) 0)
                                     (fx= (hash-length s.spine-seqs) 0)))
                 (fx= (emmu-arena-dram-live-blocks s.arena) 0)
                 (fx> (emmu-arena-dram-pool-alloc-blocks s.arena) 0))
        (emmu-arena-dram-trim-pool! s.arena))
      (radix-evict-lru! s.radix (if force-all? (+ now 86400000) now) 256)))
  (void))

(def (admit-req! (st : server-state) (req : gen-req)) => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((t-admit (now-s))
           (V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (sharing? (not r.disable-sharing?))
           (reused (and sharing?
                        (or (and r.parent-session-id (hash-get s.session-seqs r.parent-session-id))
                            (and r.session-id (hash-get s.session-seqs r.session-id)))))
           (g-spine (and sharing? (lookup-longest-shared-prefix s r now))))
      (set! r.queue-wait-ms (max 0.0 (* (- t-admit r.t-enqueue-s) 1000.0)))
      (set! r.gpu-active-base (c-kont-engine-gpu-active-ms-total s.engine))
      (set! r.gpu-union-base (c-kont-engine-gpu-union-active-ms-total s.engine))
      (set! r.gpu-gap-base (c-kont-engine-gpu-gap-ms-total s.engine))
      (set! r.gpu-cmds-base (c-kont-engine-gpu-cmd-count s.engine))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (emmu-bitset-create V)))
          (emmu-bitset-set-all! bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let* ((sess-ok?
              (and reused
                   (using (ps reused :- pinned-session)
                     (and (< now ps.expire-ms)
                          (let-values (((ok? rsn) (kv-scope-admit-prefix ps.gov r.gov "" "" #t)))
                            (set! r.kv-admit-reason rsn)
                            ok?)
                          (or ps.offload
                              (and ps.seq (fx>= (radix-lookup s.radix ps.phash now) 0)))))))
             (lcp-sess
              (if sess-ok?
                (using (ps reused :- pinned-session) (shared-prefix-len ps.pvec r.pvec))
                0))
             (lcp-glob
              (if (and g-spine
                       (using (gp g-spine :- pinned-session)
                         (and (< now gp.expire-ms)
                              (or gp.seq gp.offload)
                              (let-values (((ok? _rsn) (kv-scope-admit-prefix gp.gov r.gov "" "" #f)))
                                ok?))))
                (using (gp g-spine :- pinned-session) (shared-prefix-len gp.pvec r.pvec))
                0))
             (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
             (lin-use-glob? (and (fx> lcp-glob 0) (fx> lcp-glob lcp-sess)))
             (lin-best-lcp (if lin-use-glob? lcp-glob lcp-sess))
             (lin-start-pos (if (and (not decoupled-ssm?) (fx> lin-best-lcp 0))
                              (model-prefix-align-pos s.model lin-best-lcp r.plen)
                              0)))
        ;; Client-Stripped `<think>` Virtual-to-Physical Prefix Alignment (`VPA-1` + `VPA-BPE-1`):
        ;; When a standard OpenAI/DeepSeek client strips Turn 1..K `<think>` from
        ;; Turn K+1's messages, skip archived retracted `<think>` spans (and admit
        ;; RoPE-safe delimiter-absorbed BPE boundary resync) to recover 100% prior
        ;; body KV reuse with exact RoPE monotonicity & 0-ULP zero bleed!
        (let-values (((vpa-used? vpa-start-pos vpa-keep-blks vpa-virt-cached
                       vpa-skipped-toks vpa-bpe-resynced? vpa-exp-spans)
                      (if (and sess-ok? (not decoupled-ssm?) (not lin-use-glob?) reused)
                        (using (ps reused :- pinned-session)
                          (let* ((play (and ps.seq (seq-block-isolated-layout ps.seq)))
                                 (spans (if (block-isolated-kv-layout? play)
                                          (block-isolated-retracted-think-spans
                                            (:- play block-isolated-kv-layout))
                                          '())))
                            (if (null? spans)
                              (values #f 0 0 0 0 #f '())
                              (let ((delim-ids (%collect-think-delimiter-ids s.tok)))
                                (let-values (((ok? _mv mp sk le proj resynced? espans)
                                              (virtual-prefix-align-with-delimiter-resync
                                                ps.pvec spans r.pvec s.max-seq-len delim-ids 4)))
                                  (if (not (and ok? (vector? proj)))
                                    (values #f 0 0 0 0 #f '())
                                    (let* ((proj-len (vector-length (:- proj :vector)))
                                           (apos (model-prefix-align-pos s.model mp proj-len))
                                           (kblks (if (fx> apos 0)
                                                    (model-prefix-keep-blocks s.model apos)
                                                    0)))
                                      (if (and (fx> apos le)
                                               (fx> apos lin-start-pos)
                                               (fx> kblks 0))
                                        (let* ((sk-before (virtual-prefix-count-skipped-before espans apos))
                                               (vcached (fxmax 0 (fx- apos sk-before))))
                                          (set! r.pvec (:- proj :vector))
                                          (set! r.plen proj-len)
                                          (atomic-fxbox-fetch-add! *vpa-virtual-prefix-hits* 1 (memory-order relaxed))
                                          (atomic-fxbox-fetch-add! *vpa-body-toks-saved*
                                                                   (fxmax 0 (fx- vcached lcp-sess))
                                                                   (memory-order relaxed))
                                          (atomic-fxbox-fetch-add! *vpa-skipped-think-toks* sk (memory-order relaxed))
                                          (when resynced?
                                            (atomic-fxbox-fetch-add! *vpa-bpe-resync-hits* 1 (memory-order relaxed)))
                                          (values #t apos kblks vcached sk resynced? espans))
                                        (values #f 0 0 0 0 #f '())))))))))
                        (values #f 0 0 0 0 #f '()))))
          (let* ((use-glob? (and (not vpa-used?) lin-use-glob?))
                 (best-lcp (if use-glob? lcp-glob lcp-sess))
                 (best-ps (if use-glob? g-spine reused))
                 (decoupled-full-hit?
                  (and decoupled-ssm? best-ps
                       (using (ps best-ps :- pinned-session)
                         (and ps.seq
                              (fx> best-lcp 0)
                              (fx= best-lcp (vector-length ps.pvec))
                              (fx< best-lcp r.plen)))))
                 (start-pos (cond
                             (vpa-used? vpa-start-pos)
                             (decoupled-ssm? (if decoupled-full-hit? best-lcp 0))
                             ((fx> best-lcp 0) (model-prefix-align-pos s.model best-lcp r.plen))
                             (else 0)))
                 (keep-blks (cond
                             (vpa-used? vpa-keep-blks)
                             (decoupled-ssm?
                              (if decoupled-full-hit?
                                (using (ps best-ps :- pinned-session) (emmu-seq-block-count ps.seq))
                                0))
                             ((fx> start-pos 0) (model-prefix-keep-blocks s.model start-pos))
                             (else 0)))
             (target-spine-toks
              (let ((lim (fx- r.plen 1))
                    (mx (if (and (> r.spine-hash 0) (fx> r.spine-tok-len 0))
                          (fxmin (fx- r.plen 1)
                                 (prefix-stratum-publish-tokens s.model r.spine-tok-len s.tokens-per-block))
                          0)))
                (let lp ((xs r.prefix-entries :- :list) (cur mx :- :fixnum)) => :fixnum
                  (if (null? xs)
                    cur
                    (let ((e (car xs)))
                      (if (pair? e)
                        (let ((tl (fxmin lim (prefix-stratum-publish-tokens
                                               s.model (:- (cdr e) :fixnum) s.tokens-per-block))))
                          (lp (cdr xs) (fxmax cur tl)))
                        (lp (cdr xs) cur)))))))
             (hydrate-ok?
              (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                    (vm-residency-prefix-hydration-admissible? ag? ma? lvl))
                  :boolean))
             (want-disk?
              (and sharing?
                   (kv-disk-store-enabled?)
                   (fx> r.plen s.tokens-per-block)
                   (or (fx= start-pos 0)
                       (and (fx> target-spine-toks start-pos)
                            (fx>= (fx- target-spine-toks start-pos) s.tokens-per-block)))))
             (probe-disk? (and want-disk? hydrate-ok?))
             (disk-hydrated? #f))
        (when (and want-disk? (not hydrate-ok?))
          (atomic-fxbox-fetch-add! *admit-pressure-suppressions* 1 (memory-order relaxed))
          (vm-residency-governor-record-prefix-suppression!))
        (if (not probe-disk?)
          (kv-disk-discard-prefetched-prefix! r.id)
          (let-values (((pseq pblks pms pkind) (kv-disk-take-prefetched-prefix! r.id)))
            (let-values (((dseq dblocks dms)
                          (if (eq? pkind 'none)
                            (kv-disk-restore-prefix! s.arena max-blks r.pvec r.plen (kv-scope-composite-scope-key r.gov))
                            (values pseq pblks pms))))
              (let ((cached-toks (if (and dseq (fx> dblocks 0)) (fx* dblocks s.tokens-per-block) 0)))
                (if (and dseq (spec-disk-prefix-admissible? start-pos cached-toks r.plen))
                  (begin
                    (set! r.seq dseq)
                    (set! r.prefill-pos cached-toks)
                    (set! r.ttl-hit? #t)
                    (set! r.ttl-cached cached-toks)
                    (set! r.disk-restored? #t)
                    (set! r.dram-restore-ms dms)
                    (set! disk-hydrated? #t)
                    (let* ((dlay (seq-block-isolated-layout dseq))
                           (dspans (if (block-isolated-kv-layout? dlay)
                                     (block-isolated-archived-think-count (:- dlay block-isolated-kv-layout))
                                     0)))
                      (when (fx> dspans 0)
                        (atomic-fxbox-fetch-add! *vpa-disk-spans-restored* dspans (memory-order relaxed))
                        (spec-vpa-record-req-meta! r.id
                          `((vpa-disk-spans-restored . ,dspans)))))
                    (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                    (record-disk-cartridge-hit! cached-toks)
                    (when (and (> r.spine-hash 0) (fx> r.spine-tok-len 0)
                               (fx<= (prefix-stratum-publish-tokens s.model r.spine-tok-len s.tokens-per-block) cached-toks))
                      (pin-one-prefix-hash! s r r.spine-hash r.spine-tok-len now))
                    (for-each
                      (lambda (entry)
                        (when (pair? entry)
                          (let ((ph (car entry))
                                (tl (:- (cdr entry) :fixnum)))
                            (when (and (> ph 0) (fx> tl 0)
                                       (fx<= (prefix-stratum-publish-tokens s.model tl s.tokens-per-block) cached-toks))
                              (pin-one-prefix-hash! s r ph tl now)))))
                      r.prefix-entries))
                  (when dseq
                    (when (fx>= cached-toks r.plen)
                      (atomic-fxbox-fetch-add! *disk-overhydrate-rejects* 1 (memory-order relaxed)))
                    (emmu-seq-release-all! dseq)))))))
        (unless disk-hydrated?
          (let-values (((sb-seq sb-tok)
                        (if (and (= r.spine-hash 0)
                                 (or (not (and (fx> start-pos 0) (fx> keep-blks 0)))
                                     (fx<= r.plen s.tokens-per-block)))
                          (lookup-subblock-prompt-prefix! s r now)
                          (values #f -1))))
            (cond
              ((and sb-seq (fx>= sb-tok 0))
               (set! r.seq sb-seq)
               (set! r.prefill-pos r.plen)
               (set! r.gen-ids (list sb-tok))
               (set! r.last-tok sb-tok)
               (set! r.decode-step 1)
               (set! r.spec-passes 1)
               (set! r.ttl-hit? #t)
               (set! r.ttl-cached r.plen)
               (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
               (when r.stream?
                 (fanout-post-emit-token! s r sb-tok)))
              ((and (fx> start-pos 0) (fx> keep-blks 0))
               (using (ps best-ps :- pinned-session)
                 (let-values (((ready? from-dram? rest-ms)
                               (restore-pinned-entry-to-hbm! s ps (not use-glob?) max-blks now)))
                   (if (and ready? ps.seq)
                     (begin
                       (set! r.ttl-hit? #t)
                       (set! r.ttl-cached (if vpa-used? vpa-virt-cached start-pos))
                       (set! r.dram-restored? from-dram?)
                       (set! r.dram-restore-ms rest-ms)
                       (set! r.global-spine-hit? use-glob?)
                       (set! r.seq (emmu-seq-fork-prefix ps.seq keep-blks))
                       (let ((p-lay (seq-block-isolated-layout ps.seq)))
                         (when (block-isolated-kv-layout? p-lay)
                           (if (and vpa-bpe-resynced? (pair? vpa-exp-spans))
                             (let ((nlay (create-block-isolated-kv-layout 0 '() audit-view?: #f)))
                               (for-each
                                 (lambda (sp)
                                   (block-isolated-begin-think-span! nlay (:- (car sp) :fixnum))
                                   (block-isolated-close-think-span! nlay (:- (cdr sp) :fixnum))
                                   (block-isolated-archive-think-span! nlay))
                                 vpa-exp-spans)
                               (attach-seq-block-isolated-layout! r.seq nlay))
                             (attach-seq-block-isolated-layout!
                               r.seq
                               (block-isolated-clone-layout (:- p-lay block-isolated-kv-layout) retract-think?: #f)))))
                       (when vpa-used?
                         (spec-vpa-record-req-meta! r.id
                           `((vpa-virtual-prefix-hit? . #t)
                             (vpa-skipped-think-tokens . ,vpa-skipped-toks)
                             (vpa-bpe-resynced? . ,vpa-bpe-resynced?))))
                       (set! r.prefill-pos start-pos)
                       (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                       (when use-glob?
                         (atomic-fxbox-fetch-add! s.global-spine-hits 1 (memory-order relaxed))))
                     (begin
                       (set! r.seq (emmu-seq-create s.arena max-blks))
                       (set! r.prefill-pos 0))))))
              (else
               (let-values (((ext-seq ext-len)
                             (if (= r.spine-hash 0)
                               (lookup-subblock-prefix-extension! s r now)
                               (values #f 0))))
                 (if (and ext-seq (fx> ext-len 0))
                   (begin
                     (set! r.seq ext-seq)
                     (set! r.prefill-pos ext-len)
                     (set! r.ttl-hit? #t)
                     (set! r.ttl-cached ext-len)
                     (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed)))
                   (begin
                     (set! r.seq (emmu-seq-create s.arena max-blks))
                     (set! r.prefill-pos 0))))))))
        (bind-contract-watch-facts! s r))))))
  (void))

;; Hierarchical stratum prefix-tree boundary tokenizer (Zero-`:t` clean).
(def (extract-stratum-prefix-entries tok
                                     (prompt-str : :string)
                                     (c4-receipt :~ opt-hash-table?)) => :list
  (if (not c4-receipt)
    '()
    (let ((raw (json-get c4-receipt "stratum_prefixes"))
          (plen-chars (string-length prompt-str)))
      (if (not (list? raw))
        '()
        (let lp ((xs raw) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((entry (car xs)))
              (if (hash-table? entry)
                (let ((ph (json-get entry "hash"))
                      (cl (json-get entry "char_len")))
                  (if (and (integer? ph) (> ph 0) (fixnum? cl) (fx> cl 0) (fx<= cl plen-chars))
                    (let ((tlen (vector-length (encode-to-vector tok (substring prompt-str 0 cl)))))
                      (lp (cdr xs)
                          (if (fx> tlen 0) (cons (cons ph tlen) acc) acc)))
                    (lp (cdr xs) acc)))
                (lp (cdr xs) acc)))))))))

(def +chat-turn-delims+
  '("<|im_end|>\n" "<|eot_id|>" "<end_of_turn>\n"))

(def (%str-prefix-at? (s : :string) (pos : :fixnum) (pat : :string)) => :boolean
  (let ((slen (string-length s)) (plen (string-length pat)))
    (if (fx> (fx+ pos plen) slen)
      #f
      (let lp ((j 0 :- :fixnum))
        (cond
          ((fx>= j plen) #t)
          ((char=? (string-ref s (fx+ pos j)) (string-ref pat j)) (lp (fx+ j 1)))
          (else #f))))))

;; Automatic chat-turn prefix boundary extractor for normal OpenAI `/v1/chat/completions`:
;; Finds immutable system-prompt & completed prior-turn end offsets in `prompt-str`
;; so decoupled-SSM (`Qwen3.5`) & GQA models pin exact shared-spine snapshots even
;; when prompts exceed `tokens-per-block` (`plen > 16`) and user turns change every round.
(def (extract-chat-turn-prefix-entries tok (prompt-str : :string) (scope-key : :string) (plen : :fixnum))
  => :list
  (let ((slen (string-length prompt-str)))
    (if (or (fx<= slen 0) (fx<= plen 4))
      '()
      (let lp ((i 0 :- :fixnum) (char-cuts '() :- :list))
        (if (fx>= i slen)
          (let build ((cs (reverse char-cuts) :- :list) (seen-tl '() :- :list) (acc '() :- :list))
            (if (null? cs)
              (reverse acc)
              (let* ((clen (:- (car cs) :fixnum))
                     (sub-pvec (encode-to-vector tok (substring prompt-str 0 clen)))
                     (tl (vector-length sub-pvec)))
                (if (and (fx>= tl 4) (fx< tl plen) (not (memv tl seen-tl)))
                  (let ((ph (hash-bytes-fnv1a-salted sub-pvec scope-key)))
                    (if (> ph 0)
                      (build (cdr cs) (cons tl seen-tl) (cons (cons ph tl) acc))
                      (build (cdr cs) seen-tl acc)))
                  (build (cdr cs) seen-tl acc)))))
          (let dlp ((ds +chat-turn-delims+ :- :list))
            (cond
              ((null? ds) (lp (fx+ i 1) char-cuts))
              ((%str-prefix-at? prompt-str i (:- (car ds) :string))
               (let ((end-pos (fx+ i (string-length (:- (car ds) :string)))))
                 (lp end-pos
                     (if (and (fx> end-pos 0) (fx< end-pos slen) (fx< (length char-cuts) 6))
                       (cons end-pos char-cuts)
                       char-cuts))))
              (else (dlp (cdr ds))))))))))

;; Canonical `gen-req` constructor shared across GPU serving and causal-context fallback.
(def (build-gen-req (st : server-state)
                    (req-id : :string)
                    (prompt-str : :string)
                    (max-toks : :fixnum)
                    (stream? : :boolean)
                    (ban-substr :? :string)
                    (session-id :? :string)
                    (tool-ttl-ms :? :fixnum)
                    (timeout-ms :? :real)
                    (contract :? plan-contract)
                    (c4-receipt :~ opt-hash-table?)
                    (producer-key : :string)
                    (spec-w : :fixnum)
                    (spec-b : :fixnum)
                    (ad-cut : :fixnum)
                    (verify-logits? : :boolean)
                    (disable-sharing? : :boolean)
                    (cdfa #f)
                    (dfa-owned? #f)
                    (stop-seqs '())
                    (sampling #f)
                    (priority-boost 0)
                    (gov-in #f)
                    (parent-sid #f)
                    enable-thinking?: (enable-thinking? : :boolean := #f)
                    thinking-budget:  (thinking-budget  : :fixnum  := 0))
  (using (s st :- server-state)
    (let* ((t-tok0 (now-s))
           (gov (if (kv-scope? gov-in)
                  gov-in
                  (default-kv-scope producer-key)))
           (scope-key (kv-scope-composite-scope-key gov))
           (pvec (encode-to-vector s.tok prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
           (s-hash (if (and c4-receipt (integer? (json-get c4-receipt "spine_hash")))
                     (json-get c4-receipt "spine_hash") 0))
           (s-clen (if (and c4-receipt (fixnum? (json-get c4-receipt "spine_char_len")))
                     (json-get c4-receipt "spine_char_len") 0))
           (s-tlen (if (and (> s-hash 0) (fx> s-clen 0) (fx<= s-clen (string-length prompt-str)))
                     (vector-length (encode-to-vector s.tok (substring prompt-str 0 s-clen)))
                     0))
           (raw-entries (extract-stratum-prefix-entries s.tok prompt-str c4-receipt))
           (p-entries
            (cond
              ((or disable-sharing? (> s-hash 0) (pair? raw-entries)) raw-entries)
              (else
               (let ((chat-entries (extract-chat-turn-prefix-entries s.tok prompt-str scope-key plen)))
                 (cond
                   ((pair? chat-entries) chat-entries)
                   ((and (fx= (c-kont-model-ssm-decoupled s.model) 1)
                         (fx>= plen 4)
                         (fx<= plen s.tokens-per-block))
                    (let* ((sub-tl (fx- plen 1))
                           (sub-pvec (subvector-prefix pvec-safe sub-tl))
                           (sub-hash (hash-bytes-fnv1a-salted sub-pvec scope-key)))
                      (if (> sub-hash 0)
                        (list (cons sub-hash sub-tl))
                        '())))
                   (else '()))))))
           (tok-ms (* (- (now-s) t-tok0) 1000.0))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms)))))
           (eseq (atomic-fxbox-fetch-add! %ascent-enqueue-seq 1 (memory-order relaxed)))
           (pboost (if (fixnum? priority-boost) (fxmax -2 (fxmin 2 priority-boost)) 0))
           (dfa-start (if cdfa (byte-dfa-start-state cdfa) -1))
           (eff-tb (if enable-thinking? (fxmax 0 thinking-budget) 0))
           (close-ids (if enable-thinking?
                        (let* ((arch (if s.model (c-kont-model-arch-name s.model) ""))
                               (tcs  (resolve-thinking-channel-spec arch)))
                          (encode-to-vector s.tok (thinking-channel-spec-close-force tcs)))
                        '#()))
           (req (make-gen-req
                  req-id pvec-safe plen (hash-bytes-fnv1a-salted pvec-safe scope-key) producer-key
                  (fxmax 1 max-toks) ban-substr stop-seqs sampling '() session-id tool-ttl-ms dl eseq pboost stream? contract
                  (make-atomic-fxbox 0)
                  #f #f #f cdfa (and cdfa dfa-owned? #t) dfa-start dfa-start '() 0 0 0 '() #f 0 #f #f 0.0 s-hash s-tlen p-entries #f
                  (if contract 0 (fxmax -2 spec-w)) (fxmax 1 spec-b) (fxmax 0 ad-cut)
                  verify-logits? disable-sharing?
                  0 0 0 0 0 2000 0 0 0.0 0 +fnv64-offset+
                  (now-s) 0.0 tok-ms 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
                  #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                  '() 0 (make-atomic-fxbox 0) #f '() 0
                  #f #f '() #f
                  gov ""
                  0 #f #f
                  (and (string? parent-sid) (fx> (string-length parent-sid) 0) parent-sid)
                  enable-thinking? eff-tb enable-thinking? 0 #f close-ids 0 #f)))
      (values req plen))))
