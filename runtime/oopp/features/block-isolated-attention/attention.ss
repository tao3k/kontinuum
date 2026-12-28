;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention
;;; Feature:   `(oopp +block-isolated-attention)` — OOPP Block-Diagonal Fact
;;;            Wave Scheduling, `0-ULP` Dual-View Causal Attention Gate & Adaptive
;;;            `Super32` Outward-Interval `SGPT × CEGAR` Progressive Bitplane Attention
;;;            (`requires: '(oopp/prefill emmu-kv/dual-view-isolation)`, `< 400 LOC`).
;;;
;;; Consumes `(oopp +prefill)` and `(emmu-kv +dual-view-isolation)` via `prefix-in`,
;;; and exports clean unprefixed names so downstream modules consume it via `prefix-in`.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32vector-blit-to-u8-le! u8-le-blit-to-f32vector!)
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/prefill/prefill oopp-prefill.)
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/epistemic-attention/sgpt-cegar-actuator
        "types.ss")

(export
  BlockIsolatedAttentionProto.
  (struct-out super32-bitplane-attention-receipt)
  allows-key?
  plan-isolated-fact-chunks
  resolve-super32-bitplane-attention!
  make-block-isolated-attention-iface)

(declare (block) (standard-bindings) (extended-bindings))

(.def (BlockIsolatedAttentionProto. self [ShannonSourceChannelContractMixin.])
  feature-name:           'oopp-block-isolated-and-super32-bitplane-attention
  implementation-name:    'oopp-out-of-order-fact-isolation-and-cegar-super32-page-in
  zero-ulp-exact?:        #t
  default-retention-bps:  10000
  default-head-dim:       64)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype BlockIsolatedAttentionProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m default-retention-bps) :fixnum) 10000)))))

(force-object BlockIsolatedAttentionProto.)

(defstruct super32-bitplane-attention-receipt
  ((admitted?                : :boolean)
   (resolution-mode          : :symbol)
   (mounted-page-ids         : :list)
   (zone0-pinned-preserved?  : :boolean)
   (delayed-needle-recalled? : :boolean)
   (dred-zombies-blocked     : :fixnum)
   (msb-only-pages           : :fixnum)
   (lsb-escalated-pages      : :fixnum)
   (exact-0ulp-winner-id     : :fixnum)
   (prefetched-winner-id     : :fixnum)
   (zero-ulp-winner-parity?  : :boolean)
   (static-4bit-flipped?     : :boolean)
   (physical-paged-bytes     : :fixnum)
   (dense-16bit-bytes        : :fixnum)
   (prefetch-shannon-gain    : :flonum)
   (actuator-proof-cert      : :integer))
  transparent: #t final: #t)

(def (plan-isolated-fact-chunks
       (lay : emuu-kv.dual-view-layout)
       (sched-opt #f)
       pyramidal-retention-bps: (ret-bps : :fixnum := 10000)) => :list
  (using (l lay :- emuu-kv.dual-view-layout)
    (let* ((_sched (or sched-opt (oopp-prefill.make-scheduler)))
           (waves
             (let lp ((b 0) (acc '()))
               (if (fx>= b l.block-count)
                 (reverse acc)
                 (if (not (emuu-kv.block-active? lay b))
                   (lp (fx+ b 1) acc)
                   (let* ((s   (s32vector-ref l.block-starts b))
                          (e   (s32vector-ref l.block-ends b))
                          (len (fxmax 1 (fx- e s)))
                          (wv  (oopp-prefill.plan-chunk
                                 b 'oopp-prefill (fx- l.block-count b)
                                 s len len len ret-bps #f)))
                     (lp (fx+ b 1) (cons wv acc))))))))
      (oopp-prefill.sort-waves-out-of-order waves))))

(def (allows-key?
       (lay : emuu-kv.dual-view-layout) (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (using (l lay :- emuu-kv.dual-view-layout)
    (cond
      ((##fx< k-pos l.shared-prefix-len) #t)
      ((and (##fx> l.dead-branch-count 0)
            (emuu-kv.dead-branch-retracted-at? lay q-pos k-pos))
       l.audit-view?)
      ((and (##fx> l.archived-think-count 0)
            (emuu-kv.archived-think-retracted-at? lay q-pos k-pos))
       (and l.audit-view? l.think-audit-retained?))
      ((and l.think-span-active?
            (##fx>= k-pos l.think-start)
            (or (##fx< l.think-end 0) (##fx< k-pos l.think-end)))
       (cond
         ((and (##fx>= q-pos l.think-start)
               (or (##fx< l.think-end 0) (##fx< q-pos l.think-end)))
          (##fx<= k-pos q-pos))
         ((and (##fx>= l.think-end 0) (##fx>= q-pos l.think-end))
          (or (not l.think-retracted?) (and l.audit-view? l.think-audit-retained?)))
         (else #f)))
      ((##fx< q-pos l.shared-prefix-len) #t)
      ((##fx< q-pos l.total-fact-end)
       (let ((qb (emuu-kv.find-block-for-pos l.block-starts l.block-ends l.block-count q-pos)))
         (if (##fx< qb 0) #f
           (and (##fx>= k-pos (##s32vector-ref l.block-starts qb))
                (##fx<  k-pos (##s32vector-ref l.block-ends qb))))))
      ((##fx>= k-pos l.total-fact-end) #t)
      (else
       (let ((kb (emuu-kv.find-block-for-pos l.block-starts l.block-ends l.block-count k-pos)))
         (if (##fx< kb 0) #t
           (or (emuu-kv.mask-bit-set? l.active-mask kb)
               (and l.audit-view? (emuu-kv.mask-bit-set? l.audit-mask kb)))))))))

(def (%vec-l2-norm (v : :f32vector)) => :flonum
  (let ((n (f32vector-length v)))
    (let lp ((i 0) (ss 0.0))
      (if (fx>= i n) (flsqrt ss)
        (let ((x (f32vector-ref v i)))
          (lp (fx+ i 1) (fl+ ss (fl* x x))))))))

(def (%static-4bit-dot (q : :f32vector) (k : :f32vector)) => :flonum
  (let* ((n (f32vector-length k))
         (mx (let lp ((i 0) (m 1.0e-9))
               (if (fx>= i n) m
                 (let ((a (flabs (f32vector-ref k i))))
                   (lp (fx+ i 1) (if (fl> a m) a m))))))
         (step (fl/ mx 7.0)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n) acc
        (let* ((kv (f32vector-ref k i))
               (qi (flround (flmax -7.0 (flmin 7.0 (fl/ kv step)))))
               (kq (fl* qi step)))
          (lp (fx+ i 1) (fl+ acc (fl* (f32vector-ref q i) kq))))))))

(def (%f32vec->slab (v : :f32vector)) => :u8vector
  (let* ((d (f32vector-length v)) (buf (make-u8vector (fx* d 4) 0)))
    (f32vector-blit-to-u8-le! v 0 buf 0 d) buf))

(def (%slab->f32vec (buf : :u8vector) (d : :fixnum)) => :f32vector
  (let ((v (make-f32vector d 0.0)))
    (u8-le-blit-to-f32vector! buf 0 v 0 d) v))

(def (resolve-super32-bitplane-attention!
       (sgpt-tbl : sgpt-page-table) (q : :f32vector) (page-keys-alist : :list)
       (tau-fault : :flonum) (fault-blocks-cap : :fixnum)
       delayed-needle-page-id: (needle-id : :fixnum := -1)
       wave-domain: (wdom : :fixnum := 1)
       gram-residual: (gram-res : :fixnum := 10)
       v-max: (v-max : :fixnum := 10)
       delta-tol: (delta-tol : :fixnum := 1)
       proto: (proto BlockIsolatedAttentionProto.))
  => super32-bitplane-attention-receipt
  (let-values (((mode mounted _pruned _scanned zombies)
                (sgpt-page-table-resolve-query
                  sgpt-tbl q gram-res v-max delta-tol tau-fault fault-blocks-cap)))
    (let* ((dim     (f32vector-length q))
           (qnorm   (%vec-l2-norm q))
           (tot-pgs (fxmax 1 (length page-keys-alist)))
           (dense-b (fxmax 1 (fx* tot-pgs (fx* dim 4))))
           (spec    (make-super32-attention-spec
                      1 8 2 (fxmax 1 (length mounted)) 64 (fxmax 1 wdom)))
           (act-rc  (dispatch-live-edvm-attention-spec! spec))
           (pcert   (edvm-attn-actuator-receipt-proof-cert act-rc))
           (mids    (map sgpt-page-entry-page-id mounted))
           (z0-ok?  (let lp ((xs mounted) (seen? #f))
                      (cond ((null? xs) (or seen? (null? mounted)))
                            ((sgpt-page-entry-zone0-anchor? (car xs)) (lp (cdr xs) #t))
                            (else (lp (cdr xs) seen?)))))
           (ndl-ok? (or (fx< needle-id 0) (and (memv needle-id mids) #t))))
      (if (null? mounted)
        (make-super32-bitplane-attention-receipt
          (not (= pcert 0)) mode '() #t ndl-ok? zombies 0 0 -1 -1 #t #f
          4 dense-b (exact->inexact (.call proto shannon-compression-gain dense-b 4)) pcert)
        (let* ((msb-recs
                 (map (lambda (p)
                        (let* ((pid (sgpt-page-entry-page-id p))
                               (kv-pair (assv pid page-keys-alist))
                               (kvec (if kv-pair (:- (cdr kv-pair) :f32vector) (sgpt-page-entry-centroid p)))
                               (slab (%f32vec->slab kvec)))
                          (let-values (((msb lsb rb) (emuu-kv.split-slab-cegar-bitplanes slab)))
                            (let* ((kmsb (%slab->f32vec (emuu-kv.reconstruct-slab-from-bitplanes (fx* dim 4) msb #f) dim))
                                   (smsb (sgpt-exact-dot-fvec q kmsb))
                                   (sext (sgpt-exact-dot-fvec q kvec))
                                   (s4b  (%static-4bit-dot q kvec)))
                              (vector pid kvec msb lsb rb smsb sext s4b)))))
                      mounted))
               (exact-win
                 (let lp ((xs (cdr msb-recs)) (bi (vector-ref (car msb-recs) 0)) (bs (vector-ref (car msb-recs) 6)))
                   (if (null? xs) bi
                     (let ((s (vector-ref (car xs) 6)))
                       (if (fl> s bs) (lp (cdr xs) (vector-ref (car xs) 0) s) (lp (cdr xs) bi bs))))))
               (q4-win
                 (let lp ((xs (cdr msb-recs)) (bi (vector-ref (car msb-recs) 0)) (bs (vector-ref (car msb-recs) 7)))
                   (if (null? xs) bi
                     (let ((s (vector-ref (car xs) 7)))
                       (if (fl> s bs) (lp (cdr xs) (vector-ref (car xs) 0) s) (lp (cdr xs) bi bs))))))
               (best-lb
                 (let lp ((xs msb-recs) (lb -inf.0))
                   (if (null? xs) lb
                     (let* ((r (car xs))
                            (v (fl- (vector-ref r 5) (fl* qnorm (vector-ref r 4)))))
                       (lp (cdr xs) (if (fl> v lb) v lb))))))
               (contenders
                 (filter (lambda (r)
                           (fl>= (fl+ (vector-ref r 5) (fl* qnorm (vector-ref r 4))) best-lb))
                         msb-recs))
               (need-esc? (fx> (length contenders) 1))
               (esc-cnt   (if need-esc? (length contenders) 0))
               (msb-cnt   (fx- (length msb-recs) esc-cnt))
               (pref-win
                 (if (not need-esc?)
                   (let lp ((xs (cdr msb-recs)) (bi (vector-ref (car msb-recs) 0)) (bs (vector-ref (car msb-recs) 5)))
                     (if (null? xs) bi
                       (let ((s (vector-ref (car xs) 5)))
                         (if (fl> s bs) (lp (cdr xs) (vector-ref (car xs) 0) s) (lp (cdr xs) bi bs)))))
                   (let lp ((xs (cdr contenders))
                            (bi (vector-ref (car contenders) 0))
                            (bs (let* ((r0 (car contenders))
                                       (k0 (%slab->f32vec
                                             (emuu-kv.reconstruct-slab-from-bitplanes
                                               (fx* dim 4) (vector-ref r0 2) (vector-ref r0 3))
                                             dim)))
                                  (sgpt-exact-dot-fvec q k0))))
                     (if (null? xs) bi
                       (let* ((rx (car xs))
                              (kx (%slab->f32vec
                                    (emuu-kv.reconstruct-slab-from-bitplanes
                                      (fx* dim 4) (vector-ref rx 2) (vector-ref rx 3))
                                    dim))
                              (sx (sgpt-exact-dot-fvec q kx)))
                         (if (fl> sx bs) (lp (cdr xs) (vector-ref rx 0) sx) (lp (cdr xs) bi bs)))))))
               (phys-b (fxmax 1 (fx+ (fx* (length msb-recs) (fx* dim 2))
                                     (fx* esc-cnt (fx* dim 2)))))
               (gain   (exact->inexact (.call proto shannon-compression-gain dense-b phys-b))))
          (make-super32-bitplane-attention-receipt
            (and (not (= pcert 0)) (fx= pref-win exact-win))
            mode mids z0-ok? ndl-ok? zombies msb-cnt esc-cnt
            exact-win pref-win (fx= pref-win exact-win) (not (fx= q4-win exact-win))
            phys-b dense-b gain pcert))))))

(defstruct block-isolated-attention-adapter () final: #t)
(defmethod {allows-key? block-isolated-attention-adapter} (lambda (_s lay q k) (allows-key? lay q k)))
(defmethod {plan-isolated-fact-chunks block-isolated-attention-adapter} (lambda (_s lay sc) (plan-isolated-fact-chunks lay sc)))
(defmethod {resolve-super32-bitplane-attention! block-isolated-attention-adapter} (lambda (_s tbl q al tf fc) (resolve-super32-bitplane-attention! tbl q al tf fc)))

(def (make-block-isolated-attention-iface)
  (OoppBlockIsolatedAttentionIface (make-block-isolated-attention-adapter)))
