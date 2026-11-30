// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ToolReentry {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import SequenceFunctions::includes;
    private import Kontinuum::kontinuumEngine;
    private import BranchIdentity::*;
    private import ProgramBranchOwner::*;
    private import InferenceRegion::*;
    private import RegionSelection::*;
    private import ParkedPrefix::*;
    private import RegionAdmission::*;
    private import MetalRetirement::*;

    enum def NextWork { enum ignoreReply; enum preparePrefix; enum prefillKnown; enum handleBoundary; enum offerDecode; }
    calc def NextWorkAfterTool {
        in acceptedReply : Boolean;
        in usablePrefix : Boolean;
        in knownInputsLeft : Integer;
        in hasPendingToken : Boolean;
        return : NextWork;
        if not acceptedReply ? NextWork::ignoreReply
        else if not usablePrefix ? NextWork::preparePrefix
        else if knownInputsLeft > 0 ? NextWork::prefillKnown
        else if not hasPendingToken ? NextWork::handleBoundary else NextWork::offerDecode
    }
    item def SubmittedPair {
        item rows : DecodePairBinding;
        item ticket : MetalSubmissionKey;
        item pinnedRoots : DeviceTableBinding[1..2];
        assert constraint { pinnedRoots->includes(rows.rowZero.tableRoot) and pinnedRoots->includes(rows.rowOne.tableRoot)
            and pinnedRoots->size() == (if rows.rowZero.tableRoot == rows.rowOne.tableRoot ? 1 else 2) }
    }
    action def RejoinAtNextDecode {
        doc /* Successful resident-prefix path. Claim the tool reply, incorporate any model-visible suffix, then freeze [B,A] for a new command. The check below samples the second admission after all suffix inputs were accepted. A prefill may also change the page mapping. */
        action wake : ClaimToolReply;
        action lookup : CheckParkedPrefix;
        in suffixInputs : Integer[0..*] ordered nonunique;
        in item cursor : ToolSuffixCursor;
        attribute consumedSuffixInputs : Integer = cursor.fedInputs->size();
        attribute hasPendingToken : Boolean = cursor.pendingToken->size() == 1;
        in mappingUnchangedThroughWriteGrant : Boolean;
        in item needed : SelectionRegime;
        in item selected : SelectedRegion;
        action batch : FreezeDecodePair;
        in item priorCommand : MetalSubmissionKey;
        out item submitted : SubmittedPair;
        bind submitted.rows = batch.frozen;
        bind lookup.lease.owner.branchId = wake.current.branchId;
        bind lookup.lease.owner.incarnation = wake.current.incarnation;
        attribute resident : Boolean = lookup.route == PrefixRoute::reuseRoot and lookup.lease.parkedRoot->size() == 1;
        assert constraint { SameProgramWait(cursor.toolWait,wake.current) and cursor.prefixEnd == lookup.lease.prefixEnd and
            cursor.fedInputs == suffixInputs and
            NextWorkAfterTool(wake.claimed,resident,suffixInputs->size() - consumedSuffixInputs,hasPendingToken) == NextWork::offerDecode }
        assert constraint { submitted.rows.rowOne.pendingToken == cursor.pendingToken and
            submitted.rows.rowOne.kvEnd == lookup.lease.prefixEnd + consumedSuffixInputs and
            (not mappingUnchangedThroughWriteGrant or submitted.rows.rowOne.tableRoot == lookup.lease.parkedRoot) }
        assert constraint { SameBranchInstance(submitted.rows.outputOneFor.branchId,submitted.rows.outputOneFor.incarnation,
            wake.current.branchId,wake.current.incarnation) and submitted.rows.outputOneFor.programId == wake.current.programId and
            submitted.rows.outputOneFor.waitId != wake.current.waitId }
        assert constraint { needed.modelPhase == ModelPhase::decode and needed.rows == 2 and
            CoversRegime(selected.regime,needed) and submitted.rows.rowOne.work.invocation.plan == selected.executable }
        assert constraint { not SameMetalSubmission(priorCommand.queueInstance,priorCommand.slotId,priorCommand.submitEpoch,
            submitted.ticket.queueInstance,submitted.ticket.slotId,submitted.ticket.submitEpoch) }
    }
    dependency eligibilityAtRegistry from CoversRegime to kontinuumEngine::compilerPlane::extensionRegistry;
    dependency prefixOwnedByRecurrentState from CheckParkedPrefix to kontinuumEngine::runtimePlane::recurrentState;
    dependency claimAtBranch from ClaimToolReply to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency bindCurrentRows from FreezeDecodePair to kontinuumEngine::runtimePlane::batchCoalescer;

    calc def ResumeAndChangeRowOrder {
        doc /* A has KV through 12 (exclusive), a pending delimiter and two new serialized inputs. B advances alone. The [B,A] submission consumes B at 22 and A at 15. */
        return : Boolean;
        item twoDecode : SelectionRegime {
            attribute :>> familyId = 17; attribute :>> factsId = 4;
            attribute :>> modelPhase default = ModelPhase::decode; attribute :>> rows default = 2;
        }
        item oneDecode : SelectionRegime :> twoDecode { attribute :>> rows = 1; }
        item singlePrefill : SelectionRegime :> oneDecode { attribute :>> modelPhase = ModelPhase::prefill; }
        attribute rootReady : Boolean = LocatePrefix(true,true,true,false) == PrefixRoute::reuseRoot;
        attribute known : Integer = 3;
        attribute accepted : Integer = NativeInputCount(ModelPhase::prefill,known,3);
        item nextBatch : DecodePairBinding {
            item :>> rowZero {
                attribute :>> kvEnd = 22; attribute :>> pendingToken = 82;
                item :>> work { attribute :>> programId = 2; attribute :>> waitId = 24; }
                item :>> tableRoot { attribute :>> bindingId = 52; }
            }
            item :>> rowOne {
                attribute :>> kvEnd = 12 + accepted; attribute :>> pendingToken = 71;
                item :>> work { attribute :>> programId = 1; attribute :>> waitId = 15; }
                item :>> tableRoot { attribute :>> bindingId = 41; }
            }
        }
        NextWorkAfterTool(true,rootReady,known,false) == NextWork::prefillKnown and
            NextWorkAfterTool(true,rootReady,known - 1,true) == NextWork::prefillKnown and
            accepted == 3 and 12 + accepted == 15 and
            NextWorkAfterTool(true,rootReady,known - accepted,true) == NextWork::offerDecode and
            not CoversRegime(oneDecode,twoDecode) and not CoversRegime(singlePrefill,oneDecode) and
            CoversRegime(twoDecode,twoDecode) and PairFitsTarget(2,2,1,1,true) and
            nextBatch.tokens == (82,71) and nextBatch.positions == (22,15) and
            nextBatch.causalLengths == (23,16) and nextBatch.rootBindings == (52,41) and
            nextBatch.outputZeroFor.programId == 2 and nextBatch.outputZeroFor.waitId == 24 and
            nextBatch.outputOneFor.programId == 1 and nextBatch.outputOneFor.waitId == 15 and
            not SameMetalSubmission(1,0,4,1,0,6)
    }
    calc def ReentryMisses {
        return : Boolean;
        item before : SelectionRegime {
            attribute :>> familyId default = 17; attribute :>> factsId default = 4;
            attribute :>> modelPhase = ModelPhase::decode; attribute :>> rows = 2;
        }
        item changedPolicy : SelectionRegime :> before { attribute :>> factsId = 5; }
        item changedModel : SelectionRegime :> before { attribute :>> familyId = 18; }
        not CoversRegime(before,changedPolicy) and not CoversRegime(before,changedModel) and
            LocatePrefix(true,true,false,false) == PrefixRoute::rebindPages and
            LocatePrefix(true,false,false,true) == PrefixRoute::restoreCopy and
            LocatePrefix(true,false,false,false) == PrefixRoute::replaySuffix and
            LocatePrefix(false,true,true,true) == PrefixRoute::replaySuffix and
            NextWorkAfterTool(false,true,0,true) == NextWork::ignoreReply and
            NextWorkAfterTool(true,false,0,true) == NextWork::preparePrefix and
            NextWorkAfterTool(true,true,0,false) == NextWork::handleBoundary and
            NextWorkAfterTool(true,true,0,true) == NextWork::offerDecode and
            not PairFitsTarget(1,2,1,1,true)
    }
}
