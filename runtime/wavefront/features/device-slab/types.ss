;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/device-slab/types
;;; Feature:   DeviceSlab (`REQ-DELC-58`)
;;;
;;; Multi-platform pure-Scheme `:clan/poo` types & contracts for epoch-quiesced
;;; sub-allocating GPU/UMA device slabs (ZERO C/FFI imports).

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (struct-out device-slab-slice)
  (struct-out device-slab)
  DeviceSlabPolicyBase.
  DeviceSlabFeatureContract)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct device-slab-slice
  ((slab-id      : :fixnum)
   (buf-id       : :fixnum)
   (offset       : :fixnum)
   (size         : :fixnum)
   (gen          : :fixnum)
   (live?        : :boolean))
  transparent: #t)

(defstruct device-slab
  ((slab-id          : :fixnum)
   (backing-buf-id   : :fixnum)
   (storage-kind     : :fixnum)
   (capacity         : :fixnum)
   (align-bytes      : :fixnum)
   (cursor           : :fixnum)
   (live-slices      : :fixnum)
   (retired-bytes    : :fixnum)
   (gen-af           : :t)
   (reclaimed?       : :boolean)
   (gate             : :t))
  transparent: #t)

(.def (DeviceSlabPolicyBase. self [])
  align-bytes:          256
  initial-slab-bytes:   (* 4 1024 1024)
  reclaim-watermark-bp: 5000
  storage-kind:         1)

(def DeviceSlabFeatureContract
  (make-feature-scope-contract
    'decode/device-slab-feature
    'device-slab
    'device-slab
    'epoch-quiesced-device-slab-allocator
    required-export-slot: 'create-slab))
