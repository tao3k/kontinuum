;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Graph-IR Blueprint Port-Residency & Linear-DPS Calibration Contract
;;; (`compiler/graph-ir/blueprint-port-contract.ss`).
;;;
;;; Calibrates `compiler/graph-ir/dag-lowerer.ss` (`lowered-dag` / `dag-node`)
;;; directly against the formal Four-Layer Fused Tile-Op Blueprint & Linear DPS
;;; invariants without creating any upward dependency on `kernel/`:
;;;   - Every node carries an explicit residency tier (`hot-gpu`, `warm-uma`,
;;;     `cold-bitplane`, `packstore`) and output ownership (`dps-out` or `cow-state`).
;;;   - Cross-tier edges require an explicit migration node (zero silent copies).
;;;   - Dispatched fusion savings strictly satisfy `unfused - fused == saved`.
;;;
;;; Strictly ZERO `kernel/` imports, ZERO C/FFI, ZERO raw mutexes.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        "./dag-lowerer.ss")

(export
  (struct-out dag-node-port-annotation)
  (struct-out dag-blueprint-contract-report)
  annotate-lowered-dag-ports
  verify-lowered-dag-residency-and-dps-contract)

(defstruct dag-node-port-annotation
  ((node-id          : :fixnum)
   (op               : :symbol)
   (residency-tier   : :symbol)
   (output-ownership : :symbol)
   (exclusive-lease? : :boolean)
   (fused?           : :boolean))
  id: tao3k/kontinuum/compiler/graph-ir#dag-node-port-annotation
  transparent: #t
  final: #t)

(defstruct dag-blueprint-contract-report
  ((admitted?                : :boolean)
   (reason                   : :symbol)
   (node-count               : :fixnum)
   (cow-state-nodes          : :fixnum)
   (dps-output-nodes         : :fixnum)
   (explicit-migration-edges : :fixnum)
   (silent-cross-tier-edges  : :fixnum)
   (dispatch-accounting-ok?  : :boolean)
   (annotations              : :list))
  id: tao3k/kontinuum/compiler/graph-ir#dag-blueprint-contract-report
  transparent: #t
  final: #t)

(def (%op->default-tier (op : :symbol)) => :symbol
  (let ((s (symbol->string op)))
    (cond
      ((str-find-sub s "bitplane") 'cold-bitplane)
      ((str-find-sub s "packstore") 'packstore)
      ((str-find-sub s "cpu") 'warm-uma)
      (else 'hot-gpu))))

(def (%op->output-ownership (op : :symbol)) => :symbol
  (let ((s (symbol->string op)))
    (if (or (str-find-sub s "ssm")
            (str-find-sub s "gdn")
            (str-find-sub s "kv")
            (str-find-sub s "attn"))
      'cow-state
      'dps-out)))

(def (annotate-lowered-dag-ports (dag : lowered-dag)) => :list
  (map (lambda ((n : dag-node))
         (let* ((op   (dag-node-op n))
                (tier (%op->default-tier op))
                (own  (%op->output-ownership op)))
           (make-dag-node-port-annotation
             (dag-node-id n)
             op
             tier
             own
             (eq? own 'dps-out)
             (dag-node-fused? n))))
       (lowered-dag-nodes dag)))

(def (verify-lowered-dag-residency-and-dps-contract (dag : lowered-dag)
                                                    (explicit-migrations : :list := '()))
  => dag-blueprint-contract-report
  (let* ((anns       (annotate-lowered-dag-ports dag))
         (tier-tbl   (make-hash-table-eq))
         (cow-cnt    0)
         (dps-cnt    0)
         (exp-cnt    0)
         (silent-cnt 0)
         (dup-id?    #f)
         (self-dep?  #f)
         (dangle-dep? #f)
         (unfused    (lowered-dag-unfused-nodes dag))
         (fused      (lowered-dag-fused-nodes dag))
         (saved      (lowered-dag-saved-dispatches dag))
         (disp-ok?   (and (fx>= unfused 0)
                          (fx>= fused 0)
                          (fx>= saved 0)
                          (fx<= fused unfused)
                          (fx= (fx- unfused fused) saved))))
    (for-each
      (lambda ((a : dag-node-port-annotation))
        (let ((nid (dag-node-port-annotation-node-id a)))
          (if (hash-key? tier-tbl nid)
            (set! dup-id? #t)
            (hash-put! tier-tbl nid (dag-node-port-annotation-residency-tier a))))
        (if (eq? (dag-node-port-annotation-output-ownership a) 'cow-state)
          (set! cow-cnt (fx+ cow-cnt 1))
          (set! dps-cnt (fx+ dps-cnt 1))))
      anns)
    (for-each
      (lambda ((n : dag-node))
        (let ((cons-id   (dag-node-id n))
              (cons-tier (hash-ref tier-tbl (dag-node-id n) 'hot-gpu)))
          (for-each
            (lambda (dep-id)
              (cond
                ((fx= dep-id cons-id)
                 (set! self-dep? #t))
                ((not (hash-key? tier-tbl dep-id))
                 (set! dangle-dep? #t))
                (else
                 (let ((prod-tier (hash-ref tier-tbl dep-id)))
                   (unless (eq? prod-tier cons-tier)
                     (if (member (cons dep-id cons-id) explicit-migrations)
                       (set! exp-cnt (fx+ exp-cnt 1))
                       (set! silent-cnt (fx+ silent-cnt 1))))))))
            (dag-node-deps n))))
      (lowered-dag-nodes dag))
    (let ((ok? (and disp-ok?
                    (not dup-id?)
                    (not self-dep?)
                    (not dangle-dep?)
                    (fx= silent-cnt 0))))
      (make-dag-blueprint-contract-report
        ok?
        (cond
          ((not disp-ok?)        'dispatch-accounting-mismatch)
          (dup-id?               'duplicate-node-id)
          (self-dep?             'self-dependency-edge)
          (dangle-dep?           'dangling-dependency-edge)
          ((fx> silent-cnt 0)    'silent-cross-tier-edge-detected)
          (else                  'admitted))
        (length anns)
        cow-cnt
        dps-cnt
        exp-cnt
        silent-cnt
        disp-ok?
        anns))))
