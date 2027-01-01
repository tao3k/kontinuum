;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
;;;
;;; Hardware-Adaptive Fixed-Base + On-Demand Elastic Surge Zero-`mmap`
;;; `F_NOCACHE` Metal GPU Expert Slab Pool Facade (`runtime/wavefront/lumi-nocache-slab.ss`).
;;; Re-exports core, surge, and concurrent-DAG Q2/Q3 requantization modules
;;; with 100% symbol & struct parity.

(import "device-program.ss"
        "lumi-nocache-slab-core.ss"
        "lumi-nocache-slab-surge.ss"
        "lumi-nocache-slab-q2.ss")

(export
  (struct-out lumi-nocache-slab)
  lumi-nocache-slab-create!
  lumi-nocache-slab-configure-q2-meta!
  lumi-nocache-slab-q3-surge-cap
  lumi-nocache-slab-q2-tail-cap
  lumi-nocache-slab-min-total-live
  lumi-nocache-slab-tier1-arg
  lumi-nocache-slab-t1-slot-eid
  lumi-nocache-slab-slot-gpu-addrs
  lumi-nocache-slab-load-plans!
  lumi-nocache-slab-blit-t2-to-t1!
  lumi-nocache-slab-blit-q4-surge-to-t1!
  lumi-nocache-slab-record-evicts!
  lumi-nocache-slab-mount-tri-surge!
  lumi-nocache-slab-mount-dual-surge!
  lumi-nocache-slab-mount-surge!
  lumi-nocache-slab-unload-surge!
  lumi-nocache-slab-load-surge-plans!
  lumi-nocache-slab-blit-t2-to-surge!
  lumi-nocache-slab-blit-t2-batch-to-surge!
  lumi-nocache-slab-evict-q2-eid!
  lumi-nocache-slab-pack-concurrent-requant-batch!
  lumi-nocache-slab-requant-buf-to-q2-surge!
  lumi-nocache-slab-demote-q4-slot-to-q2!
  lumi-nocache-slab-demote-t1-slot-to-q2!
  lumi-nocache-slab-load-q2-surge-plans!
  lumi-nocache-slab-causal-unload-owner!
  lumi-nocache-slab-lookup-surge-slot
  lumi-nocache-slab-lookup-q2-surge-slot
  lumi-nocache-slab-lookup-any-surge-slot
  lumi-nocache-slab-surge-arg
  lumi-nocache-slab-surge-slot-gpu-addrs
  lumi-nocache-slab-q2-surge-slot-gpu-addrs
  lumi-nocache-slab-surge-live-at
  lumi-nocache-slab-surge-live-count
  lumi-nocache-slab-q2-surge-live-at
  lumi-nocache-slab-q2-surge-live-count
  lumi-nocache-slab-close!
  lumi-nocache-slab-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def (lumi-nocache-slab-close! slab) => :void
  (when (and (lumi-nocache-slab? slab)
             (not (lumi-nocache-slab-closed? (:- slab lumi-nocache-slab))))
    (let* ((s    (:- slab lumi-nocache-slab))
           (prog (lumi-nocache-slab-prog s)))
      (lumi-nocache-slab-unload-surge! s #f)
      (%lumi-dag-telemetry-delete! s)
      (set! (lumi-nocache-slab-closed? s) #t)
      (when prog
        (gpu-prog-set-suppress-mmap-advise! prog #f)
        (%free-s32-bufs! prog (lumi-nocache-slab-gu-bufs s))
        (when (lumi-nocache-slab-split-gu? s)
          (%free-s32-bufs! prog (lumi-nocache-slab-up-bufs s)))
        (%free-s32-bufs! prog (lumi-nocache-slab-dn-bufs s))
        (when (fx>= (lumi-nocache-slab-tmp-addr-buf s) 0)
          (gpu-prog-free-buf! prog (lumi-nocache-slab-tmp-addr-buf s))
          (set! (lumi-nocache-slab-tmp-addr-buf s) -1)))))
  (void))

(def (lumi-nocache-slab-stats slab) => :list
  (if (not (lumi-nocache-slab? slab))
    '((lumi-nocache-active? . #f))
    (let ((s (:- slab lumi-nocache-slab)))
      (let-values (((dag-tapes dag-bars-saved) (%lumi-dag-telemetry-ref s)))
        `((lumi-nocache-active?   . ,(not (lumi-nocache-slab-closed? s)))
          (lumi-rss-budget-mib    . ,(lumi-nocache-slab-rss-budget-mib s))
          (lumi-tier1-slab-mib    . ,(lumi-nocache-slab-tier1-slab-mib s))
          (lumi-tier2-ring-mib    . ,(lumi-nocache-slab-tier2-ring-mib s))
          (lumi-nocache-loads     . ,(lumi-nocache-slab-nocache-loads s))
          (lumi-nocache-bytes-mb  . ,(quotient (lumi-nocache-slab-nocache-bytes s) 1048576))
          (lumi-inplace-evicts    . ,(lumi-nocache-slab-inplace-evicts s))
          (lumi-mmap-expert-binds . 0)
          (lumi-t2-to-t1-blits    . ,(lumi-nocache-slab-t2-to-t1-blits s))
          (lumi-t2-blit-bytes-mb  . ,(quotient (lumi-nocache-slab-t2-blit-bytes s) 1048576))
          (oeh-surge-active?      . ,(or (fx> (lumi-nocache-slab-surge-cap s) 0)
                                         (fx> (lumi-nocache-slab-q2-surge-cap s) 0)))
          (oeh-surge-cap          . ,(lumi-nocache-slab-surge-cap s))
          (oeh-q2-supported?      . ,(lumi-nocache-slab-q2-supported? s))
          (oeh-q3-supported?      . ,(lumi-nocache-slab-q3-supported? s))
          (oeh-compressed-tier    . ,(lumi-nocache-slab-compressed-tier s))
          (oeh-q3-surge-cap       . ,(lumi-nocache-slab-q3-surge-cap s))
          (oeh-q2-tail-cap        . ,(lumi-nocache-slab-q2-tail-cap s))
          (oeh-q2-surge-cap       . ,(lumi-nocache-slab-q2-surge-cap s))
          (oeh-total-surge-cap    . ,(fx+ (lumi-nocache-slab-surge-cap s)
                                          (lumi-nocache-slab-q2-surge-cap s)))
          (oeh-surge-mib          . ,(fx+ (lumi-nocache-slab-surge-mib s)
                                          (lumi-nocache-slab-q2-surge-mib s)))
          (oeh-q2-surge-mib       . ,(lumi-nocache-slab-q2-surge-mib s))
          (oeh-surge-live-slots   . ,(lumi-nocache-slab-surge-live-count s))
          (oeh-q2-surge-live-slots . ,(lumi-nocache-slab-q2-surge-live-count s))
          (oeh-q2-requants        . ,(lumi-nocache-slab-q2-requants s))
          (oeh-q2-dag-tapes       . ,dag-tapes)
          (oeh-q2-dag-bars-saved  . ,dag-bars-saved)
          (oeh-q2-demotions       . ,(lumi-nocache-slab-q2-demotions s))
          (oeh-q2-t1-spills       . ,(lumi-nocache-slab-q2-t1-spills s))
          (oeh-q4-to-t1-blits     . ,(lumi-nocache-slab-q4-to-t1-blits s))
          (oeh-surge-mounts       . ,(lumi-nocache-slab-surge-mounts s))
          (oeh-surge-unloads      . ,(lumi-nocache-slab-surge-unloads s))
          (oeh-surge-hot-loads    . ,(lumi-nocache-slab-surge-hot-loads s))
          (oeh-surge-causal-unloads . ,(fx+ (lumi-nocache-slab-surge-causal-u s)
                                            (lumi-nocache-slab-q2-causal-u s)))
          (oeh-surge-replacements . ,(lumi-nocache-slab-surge-replacements s))
          (oeh-t2-to-surge-blits  . ,(lumi-nocache-slab-t2-to-surge-blits s)))))))
