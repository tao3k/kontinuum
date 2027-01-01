;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rule `ND-9c`: M-Cone Multi-Lane Bulk Suffix Prefill & Zero-CPU
;;; Async Metal Blit Scatter into `cb_mode` (`runtime/wavefront/mimo-bulk-suffix-prefill.ss`).
;;;
;;; Collapses serial 1-token-per-lane private suffix prefill waves (`w-gen = 0`):
;;;   - Pure-Attention / Sparse-MoE: ONE single `is_tree = 1` joint stem+suffix
;;;     tree wave emitting every lane's first token + ONE disjoint zero-CPU KV
;;;     blit scatter tape into `[P_eff + b * S .. +slen_b)`.
;;;   - Hybrid GDN: reverse-order (`b = K-1 .. 0`) bulk linear suffix prefill +
;;;     zero-CPU banked GDN save & disjoint KV blit scatter (`b = 0` lands
;;;     in-place with zero KV blit!).
;;;
;;; Strictly ZERO new Metal kernels, ZERO C/FFI imports, ZERO raw mutexes.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-encoder.ss")

(export
  mimo-submit-fused-compute-and-blits!
  mimo-try-pure-attn-joint-tree-prefill!
  mimo-try-gdn-reverse-bulk-suffix-prefill!
  mimo-seed-bulk-prefill-lanes!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

;; Discover all attention KV buffers `(kv-k kv-v row-bytes kv-cap)` from compiled ops.
(def (%scan-attn-kv-layers prog) => :list
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (meta (make-u32vector 40 0)))
    (let lp ((i 0) (acc '())) => :list
      (if (fx>= i nops)
        (reverse acc)
        (begin
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-qkv-prep+)
            (let* ((kv-k (u32vector-ref meta 4))
                   (kv-v (u32vector-ref meta 5))
                   (n-kv (u32vector-ref meta 26))
                   (hd   (u32vector-ref meta 27))
                   (rbyt (fx* n-kv hd 2))
                   (kcap (u32vector-ref meta 29)))
              (lp (fx+ i 1) (cons (vector kv-k kv-v rbyt kcap) acc)))
            (lp (fx+ i 1) acc)))))))

(def (%count-kv-gdn-blit-recs (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list)) => :fixnum
  (let ((kv-recs
          (if (null? kv-copies)
            0
            (let lp ((ls kv-layers) (n 0))
              (if (null? ls) n
                (let* ((lv    (car ls))
                       (same? (fx= (vector-ref lv 0) (vector-ref lv 1))))
                  (lp (cdr ls) (fx+ n (fx* (length kv-copies) (if same? 1 2))))))))))
    (fx+ kv-recs (length gdn-saves))))

(def (%pack-kv-gdn-blits! (tape : :u8vector) (idx0 : :fixnum)
                          (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list)) => :fixnum
  (let ((idx idx0))
    (for-each
      (lambda (gs)
        (let ((lh       (vector-ref gs 0))
              (bh       (vector-ref gs 1))
              (esz      (vector-ref gs 2))
              (b        (vector-ref gs 3))
              (to-bank? (vector-ref gs 4)))
          (if to-bank?
            (pack-gpu-blit-copy-256b! tape idx lh bh esz 0 (* b esz))
            (pack-gpu-blit-copy-256b! tape idx bh lh esz (* b esz) 0))
          (set! idx (fx+ idx 1))))
      gdn-saves)
    (for-each
      (lambda (cp)
        (let ((spos (vector-ref cp 0))
              (dpos (vector-ref cp 1))
              (slen (vector-ref cp 2)))
          (for-each
            (lambda (lv)
              (let* ((kv-k (vector-ref lv 0))
                     (kv-v (vector-ref lv 1))
                     (rbyt (vector-ref lv 2))
                     (blen (* slen rbyt))
                     (soff (* spos rbyt))
                     (doff (* dpos rbyt)))
                (pack-gpu-blit-copy-256b! tape idx kv-k kv-k blen soff doff)
                (set! idx (fx+ idx 1))
                (unless (fx= kv-k kv-v)
                  (pack-gpu-blit-copy-256b! tape idx kv-v kv-v blen soff doff)
                  (set! idx (fx+ idx 1)))))
            kv-layers)))
      kv-copies)
    idx))

;; Submit ONE zero-CPU async blit tape scattering `(src-pos dst-pos slen)` across
;; all attention KV layers (and optional GDN save/restore entries `#(lh bh esz lane-b to-bank?)`).
(def (%submit-kv-gdn-blit-tape! prog kv-layers kv-copies gdn-saves) => :boolean
  (let ((tot (%count-kv-gdn-blit-recs kv-layers kv-copies gdn-saves)))
    (if (fx<= tot 0)
      #t
      (let* ((tape (make-u8vector (fx* tot +gpu-disp-bytes+) 0))
             (idx  (%pack-kv-gdn-blits! tape 0 kv-layers kv-copies gdn-saves))
             (tk   (gpu-prog-submit-tape! prog tape idx 0)))
        (if (fx< tk 0)
          #f
          (let ((rc (gpu-prog-wait-ticket! prog tk)))
            (gpu-prog-release-tickets! prog)
            (fx= rc 0)))))))

;; Single-CB zero-bubble fusion of `[pre-blits] + [compute range] + [post-blits]`:
;; collapses `2 -> 1` CB on Pure-Attn joint tree and `3*K - 1 -> K` CBs on Hybrid-GDN
;; bulk suffix prefill, leveraging Metal's sequential Blit/Compute encoder transitions
;; inside one `MTLCommandBuffer`. Strictly fail-closed when a range-submit hook is installed.
(def (mimo-submit-fused-compute-and-blits!
       prog (tenc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
       (B : :fixnum) (pos0 : :fixnum) (run-lm : :fixnum)
       (pre-gdn : :list) (kv-layers : :list) (kv-copies : :list) (post-gdn : :list)) => :boolean
  (let ((lm? (not (fx= run-lm 0))))
    (if (graph-tape-has-range-submit-hook? tenc)
      (and (%submit-kv-gdn-blit-tape! prog '() '() pre-gdn)
           (let* ((tk (graph-tape-submit-range! tenc op-start op-end B pos0 run-lm 0))
                  (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
             (gpu-prog-release-tickets! prog)
             (and (fx= r1 0)
                  (%submit-kv-gdn-blit-tape! prog kv-layers kv-copies post-gdn))))
      (begin
        (graph-tape-run-pre-submit! tenc op-start op-end B pos0 lm? 0)
        (let-values (((ctape cnd save-r _conc?)
                      (graph-tape-compile-or-patch-concurrent-range! tenc op-start op-end B pos0 lm? 0)))
          (let* ((n-pre  (length pre-gdn))
                 (n-post (%count-kv-gdn-blit-recs kv-layers kv-copies post-gdn))
                 (tot    (fx+ n-pre (fx+ cnd n-post)))
                 (mr     (if (and (not (fx= save-r 0)) (fx= op-end (graph-tape-encoder-n-ops tenc))) 1 0)))
            (let-values (((sub-tape sub-nd)
                          (if (and (fx= n-pre 0) (fx= n-post 0))
                            (values ctape cnd)
                            (let* ((fused (make-u8vector (fx* tot +gpu-disp-bytes+) 0))
                                   (c0    (%pack-kv-gdn-blits! fused 0 '() '() pre-gdn)))
                              (when (fx> cnd 0)
                                (subu8vector-move! ctape 0 (fx* cnd +gpu-disp-bytes+)
                                                   fused (fx* c0 +gpu-disp-bytes+)))
                              (%pack-kv-gdn-blits! fused (fx+ c0 cnd) kv-layers kv-copies post-gdn)
                              (values fused tot)))))
              (let* ((tk (gpu-prog-submit-tape! prog sub-tape sub-nd mr))
                     (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                (gpu-prog-release-tickets! prog)
                (fx= r1 0)))))))))

;; Pure-Attention / Sparse-MoE `ND-9c`: Pack `lcp-toks` (`>= 1` shared root tokens)
;; plus `K` private suffix token lists into ONE `is_tree = 1` wave, emit every lane's
;; first generated token `tok_0[b]`, and blit-scatter lanes `b = K-1 .. 1` into
;; disjoint `cb_mode` KV slots `[P_eff + b * S .. +slen_b)`.
;; Returns `#f` if inadmissible/failed, else `#(P_eff S tok0-s32 slens-u32 elapsed-ms)`.
(def (mimo-try-pure-attn-joint-tree-prefill!
       prog (tenc : graph-tape-encoder)
       (P0 : :fixnum)
       (lcp-toks : :list)
       (suf-lists : :list)
       (max-gen : :fixnum)
       (min-cap : :fixnum))
  (let* ((has-r?   (and (gpu-prog-has-recurrent? prog) #t))
         (has-p?   (and (gpu-prog-has-ple? prog) #t))
         (K        (length suf-lists))
         (lcp-keep (length lcp-toks))
         (slens    (map length suf-lists))
         (sum-s    (let lp ((xs slens) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (car xs))))))
         (max-s    (let lp ((xs slens) (m 0)) (if (null? xs) m (lp (cdr xs) (fxmax m (car xs))))))
         (min-s    (let lp ((xs slens) (m 999999)) (if (null? xs) m (lp (cdr xs) (fxmin m (car xs))))))
         (p-eff    (fx+ P0 lcp-keep))
         (S        (if (and (fx> K 0) (fx> min-cap p-eff)) (fxquotient (fx- min-cap p-eff) K) 0))
         (b-tot    (fx+ lcp-keep sum-s)))
    (if (or (fx<= min-s 0) (fx< S (fx+ max-s (fxmax 1 max-gen)))
            (not (nd9-mcone-tree-scatter-admissible?
                   has-r? has-p? K K lcp-keep sum-s max-s S P0 min-cap)))
      #f
      (let* ((t0     (%now-ms))
             (mseq   (:- (gpu-prog-max-seq prog) :fixnum))
             (nops   (:- (gpu-prog-op-count prog) :fixnum))
             (st     (make-emmu-kv-tree mseq))
             (v-toks (make-s32vector b-tot 0))
             (v-pars (make-s32vector b-tot -1))
             (spines (make-s32vector K 0))
             (offs   (make-u32vector K 0))
             (slenv  (make-u32vector K 0))
             (out-v  (make-s32vector b-tot -1))
             (meta4  (make-u32vector 4 0)))
        ;; Fill shared stem root chain `[0 .. lcp-keep - 1]`
        (let lp ((xs lcp-toks) (i 0))
          (when (pair? xs)
            (s32vector-set! v-toks i (:- (car xs) :fixnum))
            (s32vector-set! v-pars i (fx- i 1))
            (lp (cdr xs) (fx+ i 1))))
        ;; Fill disjoint lane suffix branches rooted at `lcp-keep - 1`
        (let-values (((smask min-sp)
                      (let lp ((ss suf-lists) (b 0) (cur lcp-keep) (sm 0) (msp b-tot))
                        (if (null? ss)
                          (values sm msp)
                          (let* ((slist (:- (car ss) :list))
                                 (sl    (length slist))
                                 (sp    (fx+ cur (fx- sl 1))))
                            (u32vector-set! offs b (fx- cur lcp-keep))
                            (u32vector-set! slenv b sl)
                            (s32vector-set! spines b sp)
                            (let flp ((ts slist) (k 0))
                              (when (pair? ts)
                                (let ((idx (fx+ cur k)))
                                  (s32vector-set! v-toks idx (:- (car ts) :fixnum))
                                  (s32vector-set! v-pars idx (if (fx= k 0) (fx- lcp-keep 1) (fx- idx 1))))
                                (flp (cdr ts) (fx+ k 1))))
                            (lp (cdr ss) (fx+ b 1) (fx+ cur sl)
                                (bitwise-ior sm (arithmetic-shift 1 sp))
                                (fxmin msp sp)))))))
          (if (not (emmu-kv-stage-tree! st P0 v-toks v-pars b-tot #f #f #f))
            #f
            (begin
              (gpu-prog-ensure-batch-capacity! prog b-tot)
              ;; Disjoint reverse-order KV blit scatter for lanes `b = K-1 .. 1` (`lane 0` in-place!)
              ;; fused directly behind the joint-tree compute tape in ONE Metal Command Buffer (`2 -> 1` CB!).
              (let* ((kv-lays (%scan-attn-kv-layers prog))
                     (copies  (let lp ((b (fx- K 1)) (acc '()))
                                (if (fx<= b 0)
                                  (reverse acc)
                                  (lp (fx- b 1)
                                      (cons (vector (fx+ p-eff (u32vector-ref offs b))
                                                    (fx+ p-eff (fx* b S))
                                                    (u32vector-ref slenv b))
                                            acc)))))
                     (rc (parameterize ((current-fused-prefill-spine-row min-sp)
                                        (current-nd3-spine-mask smask))
                           (let* ((r0  (gpu-prog-begin-wave!
                                         prog (emmu-kv-tree-state-eff-tokens st)
                                         b-tot 0 (emmu-kv-tree-state-plan-u8 st)))
                                  (ok? (and (fx= r0 0)
                                            (mimo-submit-fused-compute-and-blits!
                                              prog tenc 0 nops b-tot P0 1 '() kv-lays copies '()))))
                             (if ok? (gpu-prog-end-wave! prog b-tot 1 0 out-v meta4) -1)))))
                (if (or (not (fx= rc 0)) (fx> (u32vector-ref meta4 0) 0))
                  #f
                  (let ((tok0 (make-s32vector K -1)))
                    (do ((b 0 (fx+ b 1))) ((fx>= b K))
                      (s32vector-set! tok0 b (s32vector-ref out-v (s32vector-ref spines b))))
                    (gpu-prog-set-pos! prog p-eff)
                    (vector p-eff (vector tok0 slenv 1 (flmax 0.001 (fl- (%now-ms) t0))))))))))))))

;; Hybrid-GDN `ND-9c`: Reverse-order (`b = K-1 .. 0`) bulk linear suffix prefill
;; BEFORE installing the MIMO GDN bank rewriter (`lane 0` lands in-place with 0 KV blit!).
;; Returns `#f` if inadmissible/failed, else `#(tok0-s32 slens-u32 waves-used elapsed-ms)`.
(def (mimo-try-gdn-reverse-bulk-suffix-prefill!
       prog (tenc : graph-tape-encoder) gdn-bank
       (rvecs : :vector) (K : :fixnum) (N : :fixnum)
       (P : :fixnum) (S : :fixnum) (min-cap : :fixnum))
  (let* ((has-r? (and (gpu-prog-has-recurrent? prog) #t))
         (has-p? (and (gpu-prog-has-ple? prog) #t))
         (max-s  (let lp ((b 0) (m 0))
                   (if (fx>= b K) m
                     (lp (fx+ b 1) (fxmax m (s32vector-length (vector-ref rvecs b))))))))
    (if (not (and gdn-bank
                  (nd9-mcone-gdn-bulk-prefill-admissible?
                    has-r? has-p? #t K N max-s S P min-cap)))
      #f
      (let* ((t0      (%now-ms))
             (nops    (:- (gpu-prog-op-count prog) :fixnum))
             (kv-lays (%scan-attn-kv-layers prog))
             (g-ents  (vector-ref gdn-bank 5))
             (tok0    (make-s32vector K -1))
             (slenv   (make-u32vector K 0))
             (meta4   (make-u32vector 4 0)))
        (gpu-prog-ensure-batch-capacity! prog (fxmax K max-s))
        (let lp ((b (fx- K 1)))
          (if (fx< b 0)
            (vector tok0 slenv K (flmax 0.001 (fl- (%now-ms) t0)))
            (let* ((sv      (:- (vector-ref rvecs b) :s32vector))
                   (slen    (s32vector-length sv))
                   (out-v   (make-s32vector slen -1))
                   ;; Fuse `[optional restore(b) GDN] + [prefill compute(b)] + [save(b) GDN + scatter KV(b)]`
                   ;; into ONE single Metal CB per lane (`3*K - 1 -> K` CBs & host GPU drains!).
                   (pre-gdn (if (fx= b (fx- K 1))
                              '()
                              (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #f))
                                   g-ents)))
                   (saves   (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #t))
                                 g-ents))
                   (kvc     (if (fx> b 0) (list (vector P (fx+ P (fx* b S)) slen)) '()))
                   (rc      (parameterize ((current-fused-prefill-spine-row (fx- slen 1)))
                              (let* ((r0  (gpu-prog-begin-wave! prog sv slen 0 #f))
                                     (ok? (and (fx= r0 0)
                                               (mimo-submit-fused-compute-and-blits!
                                                 prog tenc 0 nops slen P 1 pre-gdn kv-lays kvc saves))))
                                (if ok? (gpu-prog-end-wave! prog slen 1 0 out-v meta4) -1)))))
              (if (or (not (fx= rc 0)) (fx> (u32vector-ref meta4 0) 0))
                #f
                (begin
                  (u32vector-set! slenv b slen)
                  (s32vector-set! tok0 b (s32vector-ref out-v (fx- slen 1)))
                  (lp (fx- b 1)))))))))))

;; Apply pre-computed bulk suffix prefill `#(tok0-s32 slenv-u32 waves ms)` to
;; `cb_mode` lane state vectors and return `(values init-w init-dec-w init-gen init-dec-ms)`.
(def (mimo-seed-bulk-prefill-lanes!
       seed-v (K : :fixnum) (S : :fixnum)
       (mgvec : :u32vector) (eos-ids : :list)
       (depths : :u32vector) (pidx : :u32vector) (gcnt : :u32vector)
       (hist : :vector) (toks : :s32vector) (done? : :vector) (outv : :vector)
       on-lane-event)
  (let ((tok0  (:- (vector-ref seed-v 0) :s32vector))
        (slenv (:- (vector-ref seed-v 1) :u32vector))
        (bw    (:- (vector-ref seed-v 2) :fixnum))
        (bms   (:- (vector-ref seed-v 3) :flonum))
        (bgen  0))
    (do ((b 0 (fx+ b 1))) ((fx>= b K))
      (let* ((sl (u32vector-ref slenv b))
             (nt (s32vector-ref tok0 b))
             (mg (u32vector-ref mgvec b)))
        (u32vector-set! pidx b sl)
        (if (and (pair? eos-ids) (memv nt eos-ids))
          (begin
            (vector-set! outv b '())
            (vector-set! done? b #t)
            (when (procedure? on-lane-event) (on-lane-event b -1 #t)))
          (begin
            (vector-set! hist b (list nt))
            (u32vector-set! gcnt b 1)
            (set! bgen (fx+ bgen 1))
            (when (procedure? on-lane-event) (on-lane-event b nt #f))
            (if (or (fx>= 1 mg) (fx>= sl S))
              (begin
                (vector-set! outv b (list nt))
                (vector-set! done? b #t)
                (when (procedure? on-lane-event) (on-lane-event b -1 #t)))
              (begin
                (u32vector-set! depths b sl)
                (s32vector-set! toks b nt)))))))
    (values bw bw bgen bms)))
