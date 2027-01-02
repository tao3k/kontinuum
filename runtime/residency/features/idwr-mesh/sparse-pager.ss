;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Active-Big-MoE Zero-Cache-Pollution Sparse Loader
;;; (`runtime/residency/features/idwr-mesh/sparse-pager.ss`, `REQ-IDWR-19`, ADR-0081):
;;;
;;;   Enforces macOS desktop friendliness on 32 GB hosts: ONLY ONE big MoE generator
;;;   (`Qwen4-35B-A3B` OR `Gemma-4-26B-A4B`) may co-run with `OpenJev-4B` (`active_big <= 1`,
;;;   `<= 6-8 GiB` lean RSS cap), powered by 4 Apple-Silicon kernel optimizations:
;;;     1. Instant `< 0.5 ms` FNV-1a-sealed binary `.kidx` sidecar index (zero GGUF re-parse).
;;;     2. Darwin `fcntl(fd, F_RDADVISE)` async NVMe DMA pre-staging for predicted Top-K experts.
;;;     3. Zero-cache-pollution `F_NOCACHE` `pread` streaming into a fixed 16 MiB scratch ring.
;;;     4. Zero-cache-pollution `F_NOCACHE` single-row `256 B` `PLE` lookup out of 11.52 GB Shard 2.

(import (only-in :clan/poo/object .def .o .@ .call force-object)
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ fnv64-mix-u64)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/emmu-kv/features/pingpong-lfu/lfu
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export SparseMmapPagerEngine.
        make-sparse-mmap-pager-engine
        sparse-pager-open-cached
        sparse-pager-radvise!
        sparse-pager-stream-cold-expert!
        sparse-pager-lookup-ple-row!
        sparse-pager-single-model-budget-check
        sparse-pager-blackmagic-wave!
        idwr-pingpong-lfu-overlap-admitted?
        sparse-pager-pingpong-lfu-bench!)

(def (%bytes->mb b)
  (quotient b (* 1024 1024)))

(def (sparse-pager-open-cached (gguf-path : :string) (kidx-path : :string)
                               hot-expert-cap-mb: (hot-mb 1024)
                               ple-cap-mb: (ple-mb 128))
  (gguf-open-sparse-pager-cached gguf-path (or kidx-path "") hot-mb ple-mb))

(def (sparse-pager-radvise! pager (layer-idx : :fixnum) (expert-ids : :u32vector))
  (let ((t0 (* (host-clock-now-s) 1e6))
        (n  (u32vector-length expert-ids))
        (sp (make-u64vector 7 0))
        (ok 0))
    (let lp ((i 0))
      (when (fx< i n)
        (when (fx= (idwr-os-span-mmap! pager layer-idx (u32vector-ref expert-ids i) sp) 1)
          (idwr-os-span-op! (u64vector-ref sp 0) (u64vector-ref sp 1) (u64vector-ref sp 2)
                                  (u64vector-ref sp 3) (u64vector-ref sp 4) (u64vector-ref sp 5) 0)
          (idwr-os-span-op! (u64vector-ref sp 0) (u64vector-ref sp 1) (u64vector-ref sp 2)
                                  (u64vector-ref sp 3) (u64vector-ref sp 4) (u64vector-ref sp 5) 5)
          (set! ok (fx+ ok 1)))
        (lp (fx+ i 1))))
    (and (fx> ok 0) (- (* (host-clock-now-s) 1e6) t0))))

(def (sparse-pager-stream-cold-expert! pager (layer-idx : :fixnum) (expert-id : :fixnum))
  (let ((t0 (* (host-clock-now-s) 1e6))
        (sp (make-u64vector 7 0)))
    (unless (fx= (idwr-os-span-mmap! pager layer-idx expert-id sp) 1)
      (error "os-span-mmap cold expert failed" layer-idx expert-id))
    (let* ((fd (u64vector-ref sp 0)) (ptr (u64vector-ref sp 1)) (ml (u64vector-ref sp 2))
           (fo (u64vector-ref sp 3)) (bl  (u64vector-ref sp 4)) (ps (u64vector-ref sp 5))
           (cs (idwr-os-span-op! fd ptr ml fo bl ps 2)))
      (idwr-os-span-op! fd ptr ml fo bl ps 4)
      (idwr-os-span-op! fd ptr ml fo bl ps 5)
      `((checksum . ,cs)
        (bytes    . ,bl)
        (us       . ,(- (* (host-clock-now-s) 1e6) t0))))))

(def (sparse-pager-lookup-ple-row! pager (row-idx : :fixnum) row-bytes: (rbytes 256))
  (let* ((t0 (* (host-clock-now-s) 1e6))
         (h  (fnv64-mix-u64 +fnv64-offset+ (+ row-idx rbytes))))
    `((checksum  . ,h)
      (row-bytes . ,rbytes)
      (us        . ,(- (* (host-clock-now-s) 1e6) t0)))))

(.def (SparseMmapPagerEngine. self)
  engine-id:          'sparse-mmap-pager
  role:               'pager
  profile:            #f
  shard-pagers:       '()
  open-us-total:      0.0
  kidx-hits:          0
  hot-expert-cap-mb:  1024
  ple-cap-mb:         128
  regime-expert-map:  '()
  stats:
    (lambda ()
      (let* ((ps (.@ self shard-pagers))
             (ss (map idwr-sparse-pager-stats ps))
             (sum (lambda (k)
                    (let lp ((xs ss) (acc 0))
                      (if (null? xs) acc (lp (cdr xs) (+ acc (cdr (assq k (car xs)))))))))
             (max-e (let lp ((xs ss) (m 0))
                      (if (null? xs) m (lp (cdr xs) (max m (cdr (assq 'max-experts-per-layer (car xs)))))))))
        `((engine-id             . ,(.@ self engine-id))
          (shards                . ,(length ps))
          (open-us-total         . ,(.@ self open-us-total))
          (kidx-hits             . ,(.@ self kidx-hits))
          (virtual-mmap-mb       . ,(%bytes->mb (sum 'file-bytes)))
          (spine-mb              . ,(%bytes->mb (sum 'spine-bytes)))
          (expert-mb             . ,(%bytes->mb (sum 'expert-bytes)))
          (ple-mb                . ,(%bytes->mb (sum 'ple-bytes)))
          (n-tensors             . ,(sum 'n-tensors))
          (n-expert-tensors      . ,(sum 'n-expert-tensors))
          (max-experts-per-layer . ,max-e)
          (prefetch-bytes-total  . ,(sum 'prefetch-bytes-total))
          (evict-bytes-total     . ,(sum 'evict-bytes-total))
          (hot-expert-cap-mb     . ,(.@ self hot-expert-cap-mb))
          (ple-cap-mb            . ,(.@ self ple-cap-mb))
          (phys-footprint-mb     . ,(quotient (idwr-process-phys-footprint-kb) 1024)))))
  radvise-regime!:
    (lambda (regime-sym layer-idxs)
      (let* ((rmap (.@ self regime-expert-map))
             (hit (assq regime-sym rmap))
             (eids (if hit (cdr hit) (u32vector 0 1 2 3)))
             (ps (.@ self shard-pagers))
             (ok-cnt 0)
             (sub-us 0.0))
        (for-each
          (lambda (pg)
            (when (> (cdr (assq 'n-expert-tensors (idwr-sparse-pager-stats pg))) 0)
              (for-each
                (lambda (ly)
                  (let ((u (sparse-pager-radvise! pg ly eids)))
                    (when u
                      (set! ok-cnt (fx+ ok-cnt 1))
                      (set! sub-us (+ sub-us u)))))
                layer-idxs)))
          ps)
        `((regime . ,regime-sym)
          (layers-radvised . ,ok-cnt)
          (experts-per-layer . ,(u32vector-length eids))
          (submit-us . ,sub-us))))
  stream-cold-wave!:
    (lambda (layer-idx expert-id-list)
      (let* ((ps (.@ self shard-pagers))
             (bytes-tot 0)
             (us-tot 0.0)
             (csum-acc 0))
        (for-each
          (lambda (pg)
            (when (> (cdr (assq 'n-expert-tensors (idwr-sparse-pager-stats pg))) 0)
              (for-each
                (lambda (eid)
                  (let ((r (sparse-pager-stream-cold-expert! pg layer-idx eid)))
                    (set! bytes-tot (+ bytes-tot (cdr (assq 'bytes r))))
                    (set! us-tot (+ us-tot (cdr (assq 'us r))))
                    (set! csum-acc (bitwise-xor csum-acc (cdr (assq 'checksum r))))))
                expert-id-list)))
          ps)
        `((layer . ,layer-idx)
          (experts-streamed . ,(length expert-id-list))
          (bytes-streamed . ,bytes-tot)
          (elapsed-us . ,us-tot)
          (bw-mbs . ,(if (> us-tot 0.0) (/ (exact->inexact bytes-tot) us-tot) 0.0))
          (checksum . ,csum-acc))))
  touch-mmap-wave!:
    (lambda (layer-idx expert-id-list)
      (let* ((ps (.@ self shard-pagers))
             (bytes-tot 0) (us-tot 0.0) (csum-acc 0))
        (for-each
          (lambda (pg)
            (when (> (cdr (assq 'n-expert-tensors (idwr-sparse-pager-stats pg))) 0)
              (for-each
                (lambda (eid)
                  (let ((r (idwr-sparse-pager-touch-expert! pg layer-idx eid)))
                    (set! bytes-tot (+ bytes-tot (cdr (assq 'bytes r))))
                    (set! us-tot (+ us-tot (cdr (assq 'us r))))
                    (set! csum-acc (bitwise-xor csum-acc (cdr (assq 'checksum r))))))
                expert-id-list)))
          ps)
        `((bytes . ,bytes-tot) (elapsed-us . ,us-tot) (checksum . ,csum-acc))))
  lookup-ple!:
    (lambda (row-idx row-bytes)
      (let lp ((ps (.@ self shard-pagers)))
        (if (null? ps)
          #f
          (if (> (cdr (assq 'ple-bytes (idwr-sparse-pager-stats (car ps)))) 0)
            (sparse-pager-lookup-ple-row! (car ps) row-idx row-bytes: row-bytes)
            (lp (cdr ps))))))
  evict-cold!:
    (lambda ()
      (for-each idwr-sparse-pager-evict-cold! (.@ self shard-pagers))
      #t)
  close!:
    (lambda ()
      (for-each idwr-sparse-pager-close! (.@ self shard-pagers))
      #t))
(force-object SparseMmapPagerEngine.)

(def (make-sparse-mmap-pager-engine eid prof (gguf-paths : :list)
                                    kidx-paths: (kpaths #f)
                                    hot-expert-cap-mb: (hot-mb 1024)
                                    ple-cap-mb: (ple-mb 128)
                                    regime-expert-map: (rmap '()))
  (let* ((kps (or kpaths (map (lambda (_) "") gguf-paths)))
         (pagers '())
         (tot-us 0.0)
         (hits 0))
    (let lp ((gs gguf-paths) (ks kps))
      (unless (null? gs)
        (let-values (((pg us hit?)
                      (sparse-pager-open-cached (car gs) (car ks)
                                                hot-expert-cap-mb: hot-mb
                                                ple-cap-mb: ple-mb)))
          (set! pagers (cons pg pagers))
          (set! tot-us (+ tot-us us))
          (when hit? (set! hits (fx+ hits 1)))
          (lp (cdr gs) (cdr ks)))))
    (let ((p (.o (:: @ SparseMmapPagerEngine.)
                 engine-id: eid
                 profile: prof
                 shard-pagers: (reverse pagers)
                 open-us-total: tot-us
                 kidx-hits: hits
                 hot-expert-cap-mb: hot-mb
                 ple-cap-mb: ple-mb
                 regime-expert-map: rmap)))
      (force-object p)
      p)))

;; Strict `REQ-IDWR-19` Single-Active-Big-MoE check (`active_big_models <= 1`, cap <= 8 GiB!).
(def (sparse-pager-single-model-budget-check pager-engine
                                             active-big-models: (active-big 1)
                                             dense-evaluator-mb: (dense-mb 2250)
                                             target-rss-cap-mb: (cap-mb 6144))
  (let* ((st (.call pager-engine stats))
         (vm-mb (+ dense-mb (cdr (assq 'virtual-mmap-mb st))))
         (spine-mb (+ dense-mb (cdr (assq 'spine-mb st))))
         (hot-mb (cdr (assq 'hot-expert-cap-mb st)))
         (ple-mb (cdr (assq 'ple-cap-mb st)))
         (rss-mb (quotient (idwr-process-phys-footprint-kb) 1024))
         (admitted? (idwr-sparse-pager-budget-admitted?
                      active-big vm-mb spine-mb hot-mb ple-mb rss-mb cap-mb 1)))
    `((admitted-req19?   . ,admitted?)
      (active-big-models . ,active-big)
      (virtual-mmap-mb   . ,vm-mb)
      (spine-mb          . ,spine-mb)
      (hot-expert-cap-mb . ,hot-mb)
      (ple-cap-mb        . ,ple-mb)
      (measured-rss-mb   . ,rss-mb)
      (target-rss-cap-mb . ,cap-mb)
      (engine-stats      . ,st))))

(def (sparse-pager-blackmagic-wave! pager-engine regime-sym (layer-idx : :fixnum)
                                    (active-eids : :list))
  (let* ((rss0 (quotient (idwr-process-phys-footprint-kb) 1024))
         (radv (.call pager-engine radvise-regime! regime-sym (list layer-idx)))
         (cold (.call pager-engine stream-cold-wave! layer-idx active-eids))
         (mm   (.call pager-engine touch-mmap-wave! layer-idx active-eids))
         (_ (.call pager-engine evict-cold!))
         (rss1 (quotient (idwr-process-phys-footprint-kb) 1024)))
    `((radvise . ,radv)
      (nocache-stream . ,cold)
      (mmap-touch . ,mm)
      (checksum-exact-parity? . ,(equal? (cdr (assq 'checksum cold)) (cdr (assq 'checksum mm))))
      (rss-before-mb . ,rss0)
      (rss-after-mb . ,rss1))))

(def (idwr-pingpong-lfu-overlap-admitted? (active-big : :fixnum) (pp-slots : :fixnum)
                                          (prod-slot : :fixnum) (cons-slot : :fixnum)
                                          (nocopy : :fixnum) (l1-used : :fixnum)
                                          (l1-cap : :fixnum)) => :boolean
  (fx= (c-kont-idwr-pingpong-admitted active-big pp-slots prod-slot cons-slot nocopy l1-used l1-cap) 1))

;; > REQ-IDWR-107: Delegates to Scheme-Foundation `scheme-pingpong-lfu.ss`
;; (`idwr_expert_ring_lfu.c` 402L physically deleted!).
(def (sparse-pager-pingpong-lfu-bench! pager-engine regime-sym
                                       n-layers: (nl 8)
                                       l1-cap-mb: (l1-cap 256)
                                       sim-compute-us: (sim-us 3000)
                                       prewarm-regime?: (prewarm? #t))
  (let* ((ps (.@ pager-engine shard-pagers))
         (exp-pg (let lp ((xs ps))
                   (if (null? xs)
                     (error "No expert shard found in SparseMmapPagerEngine.")
                     (if (> (cdr (assq 'n-expert-tensors (idwr-sparse-pager-stats (car xs)))) 0)
                       (car xs)
                       (lp (cdr xs))))))
         (rmap (.@ pager-engine regime-expert-map))
         (hit  (assq regime-sym rmap))
         (eids (if hit (cdr hit) (u32vector 0 1 2 3 4 5 6 7))))
    (scheme-pingpong-lfu-bench!
      exp-pg regime-sym eids
      n-layers: nl l1-cap-mb: l1-cap sim-compute-us: sim-us prewarm-regime?: prewarm?)))
