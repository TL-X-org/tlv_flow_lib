\m5_TLV_version 1d: tl-x.org
\SV
/*
Copyright (c) 2014, Intel Corporation

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright notice,
      this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of Intel Corporation nor the names of its contributors
      may be used to endorse or promote products derived from this software
      without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
*/

\m5
   use(m5-1.0)

   / Scope arguments, |pipe@stage[/trans] (e.g. "|in@1/trans"), are parsed by the fns below, which
   / report an error for a malformed arg. (A stage expression may contain "/" only within unnested
   / parentheses.) They are used to wrap macros taking |pipe, @stage argument pairs and a /trans
   / argument in versions taking scope arguments.
   / (Wrappers put the wrapped macro's args on a continuation line, keeping them out of its
   / "Instantiated ... as:" comment, which would break on an arg value containing a newline, as when
   / the wrapper's ")" is on its own line, in older SandPiper versions.)
   /
   / The given regex replacement of the parsed scope arg, where \1 is |pipe, \2 is @stage, and \4 is
   / /trans (or empty).
   fn(scope_arg_part, Scope, Replacement, {
      var(Re, ['^\([^@]*\)\(@\([^/(]\|([^)]*)\)*\)\(/.*\)?$'])
      error_if(m5_calc(m5_regex(m5_Scope, m5_Re) < 0),
               ['Expected a |pipe@stage[/trans] scope argument, got "']m5_Scope['".'])
      ~regex(m5_Scope, m5_Re, m5_Replacement)
   })
   / The |pipe and @stage of a scope arg, as an unquoted list, so it supplies two arguments to a
   / macro call. An empty argument (an omitted optional scope) supplies two empty arguments.
   fn(split_stage, Scope, {
      / Form the returned quoted argument list and evaluate it on return.
      on_return(eval, *[
         ~if_eq(m5_Scope, [''], [
            ~([','])
         ], [
            ~scope_arg_part(m5_Scope, ['['\1'], ['\2']'])
         ])
      ])
   })
   / The /trans of a scope arg (or empty), empty for an empty argument.
   fn(scope_trans, Scope, {
      ~if_neq(m5_Scope, [''], [
         ~scope_arg_part(m5_Scope, ['\4'])
      ])
   })
   / The wrapped macros take a /_trans arg for their (first) input and internal transaction scopes,
   / and trailing optional per-scope /trans args (passed by the wrappers) that default, if omitted,
   / to /_trans. Push var <Name> as the arg (Trans) at position ArgNum, if given (per ArgCnt, i.e.
   / $#), or as Default, and <Name>_ind as the extra indentation for code under that scope.
   fn(push_trans, Name, ArgCnt, ArgNum, Trans, Default, {
      var(Val, m5_if(m5_ArgCnt < m5_ArgNum, m5_Default, m5_Trans))
      on_return(push_var, m5_Name, m5_Val)
      on_return(push_var, m5_Name['_ind'], m5_if_eq(m5_Val, [''], [''], ['   ']))
   })
   fn(pop_trans, Name, {
      on_return(pop, m5_Name)
      on_return(pop, m5_Name['_ind'])
   })

// =====================================================
// A TL-Verilog library file for transaction flow components
// =====================================================

// This library relies on macros defined in generic_tlv.m4 and rw_tlv.m4.
// See comments in rw_tlv.m4 describing conventions for TLV M4 library files.

// Macros defined in this file provide a few standard interfaces so that macros
// plug together with minimal stitching logic.

// The Backpressure Interface
//
// Flow control between flow components, is generally supported through a "ready/valid" interface (though using
// signal names ("blocked" and "avail", which are more explicit in TL-Verilog context).
//   o $avail ("valid") is an indication from the upstream component that it has a transaction to pass along.
//   o $blocked (inverse of "ready") is an indication from the downstream component that it is unable (or unwilling)
//     to accept an available transaction, if there is one.
// So, a transaction is $accepted if $avail && ! $blocked. $accepted is generated by the downstream component.
// (In TL-Verilog, $accepted would generally be named "$valid" for downstream logic, but we wish to avoid confusion
// with the industry-accepted "ready/valid" terminology, where "valid" is with respect to the upstream component.)
//
// These three signals exist in the same pipestage, which we'll refer to here as |_pipe@_stage.
//
// Additionally, flow components propagate reset. By convention, components provide downstream a
// |_out_pipe@_out_stage$reset connected directly to the input reset. The input reset is, by default
// |_in_pipe@_in_stage@reset from the first of the inputs. An alternate input reset can be provided
// (as a reference from |_in_pipe@_in_stage).
//
// So, more explicitly, the "ready/valid" interface typically use by connected flow components in
// this library is:
// 
// From upstream:
//   |_pipe
//      @_stage
//         $avail         // A transaction is available for consumption.
//         ?$avail        // (though downstream should consume on ?$accepted)
//            $ANY        // input transaction
//         $reset         // The reset, unless an alternate is provided.
// From downstream:
//   |_pipe
//      @_stage
//         $blocked  // Unable to accept a transaction. (Typically provided in the previous stage, for
//                   //   consumption in this stage.)
//         $accepted = $avail && ! $blocked;
//
//
// Timing Conventions:
//
// Flow macros supporting the $avail/$blocked interface at |_pipe@_stage perform logic with the following
// timing by default:
//
//   |_pipe
//      @_stage
//         // Upstream:
//         //   o provides $avail (probably from the previous stage)
//         //   o provides $ANY
//         // Downstream:
//         //   o provides $blocked (probably from the previous stage, unless $blocked propagates from
//         //                        next stage, like stall)
//         //   o provides $accepted (as a courtesy, = $avail & ! $blocked)
//
// Component macros that support a $blocked interface at their input take arguments:
//   |_in_pipe, and @_in_stage.
//
// Component macros that support a $avail interface at their output take arguments:
//   |_out_pipe, and @_out_stage.





//===============================
//
// Flow Component Helpers
//

// Common code for "avail/blocked"-protocol inputs.
// Defines $accepted (for optional upstream use) and $reset_in (for optional internal use) for
// each input. ($reset_in of the first input should be propagated to $reset of outputs).
// Args:
//   /_top: Top scope.
//   _ins: List of inputs: |pipe, @stage, ...
//   _outs: List of outputs: |pipe, @stage, ...
//   $_reset1: (opt) The reference to use for the reset signal relative to the first input |pipe, @stage,
//             if not $reset.
\TLV flow_interface(/_top, _ins, _outs, $_reset1)
   m5+flow_inputs(/_top, ['_ins'], $_reset1)
   m5+flow_outputs(/_top, ['_outs'])

// Helpers for the above macro.
\TLV flow_inputs(/_top, _ins, $_reset)
   m4_ifelse(['_ins'], [''], [''],
   ['// Avail/Blocked Input:
   m4_argn(1, _ins)
      m4_argn(2, _ins)
         $accepted = $avail && ! $blocked;  // provided for optional upstream use.
         $reset_in = m4_ifelse($_reset, [''], ['$reset'], [' $_reset']);
         `BOGUS_USE($accepted $reset_in)
   m5+flow_inputs(/_top, m4_quote(m4_shift(m4_shift(_ins))), m4_quote(m4_shift(_resets)))
   '])
\TLV flow_outputs(/_top, _outs)
   m4_ifelse(['_outs'], [''], [''],
   ['// Avail/Blocked Output:
   m4_argn(1, _outs)
      m4_argn(2, _outs)
         `BOGUS_USE($reset) // Output pipes must provide $reset.
   m5+flow_outputs(/_top, m4_quote(m4_shift(m4_shift(_outs))))
   '])


// VIZ Helpers
// -----------
// A transaction flow is constructed visually as a graph of line segments with vertices
// ("steering points") that may be flip-flops, represented by dots. Each transaction is
// represented by a Fabric.Object (generally a Fabric.Group). This Fabric.Object will generally
// have originX/Y = "center" and this center moves from point to point along the flow, each
// cycle from on dot (flip-flop) to the next along the flow (or staying put).
//
// Segments in the flow correspond to transaction scopes in the logical design hierarchy.
// Flow macros connect scopes and own the steering points.
//
// Transactions, lines, and dots are created withing VizElements as follows:
//   - Transactions are held in a JavaScript object within the VizElement of the top-level scope of
//     the transaction--the scope within which the transaction remains contained, and they are
//     rendered in this element's overlay.
//   - Fabric.Line's are created by their corresponding VizElement by the macro whose output
//     is the segment scope, but in the common ancestor scope of the macro instantiations
//     providing their input and output (so the segment will be contained within its component's
//     box).
//   - Fabric.Circles for flops are created by their macros in and by the scope of the macro
//     instantiation.
//
// Each flow macro is, therefore, responsible for:
//   - creating dots for its flip-flops and defining its steering points (in its own scope)
//   - creating segments between its own steering points
//   - informing its input scopes of their output segment destination points (by assigning its
//     VizElement's getOutputPoint() to return {point: {left: ..., top: ...}, scope: ...})
//   - defining the \viz_js block of their output scopes to create segments (in the common
//     ancestor scope of the macro instantiations providing their input and output (as specified
//     by a macro parameter))
//   - animating the movement of transactions that terminate at internal flops from their
//     upstream flip-flops or points of origin


//   _trans_top_scope_js: JS expression for the top-level scope of the transaction. This scope's
//                        VizJSContext holds the transaction and segment Fabric.Objects.
//...

// Instantiate a \viz_js block for transaction scope that creates a segment.
// Args:
//   _segment_scope_js: JS expression for the VizElement to hold the segment Fabric.Object.
//   _from_scope_js: JS expression for the transaction ($ANY) scope from which the transaction
//                   comes.
\TLV segment_viz(_segment_scope_js, _from_scope_js)
   \viz_js
      init() {
         let segment_scope = _trans_top_scope_js
         let from_scope = _from_scope_js
         if (!trans_scope.trans_segments) {
            trans_scope.trans_segments = []
         }
         let makeSegment = () => {
            
            new fabric.Line(
               [],
               {}
            )
         }
         trans_scope.trans_segments.push()


//===============================
//
// Combinational Flow Components
//


// Arbitration MUX with 2 inputs.
//
// Inputs and output implement the "avail/blocked" protocol.
// Input 1 has priority over input 2.
// There is no storage.
// Deprecated as an export. Internal use only. (Use arb2_v2.)
\TLV arb2(/_top, |_in1, @_in1, |_in2, @_in2, |_out, @_out, /_trans, $_reset1, /_in2_trans, /_out_trans)
   m5+flow_interface(/_top, [' |_in1, @_in1, |_in2, @_in2'], [' |_out, @_out'], $_reset1)
   m5_push_trans(in2_trans, $#, 10, /_in2_trans, /_trans)
   m5_push_trans(out_trans, $#, 11, /_out_trans, /_trans)
   // In1 is blocked if output is blocked.
   |_in1
      @_in1
         $blocked = /_top|_out>>m5_align(@_out, @_in1)$blocked;
   // In2 is blocked if output is blocked or in1 is available.
   |_in2
      @_in2
         $blocked = /_top|_out>>m5_align(@_out, @_in2)$blocked ||
                    /_top|_in1>>m5_align(@_in1, @_in2)$avail;
   // Output comes from in1 if available, otherwise, in2.
   |_out
      @_out
         $reset = /_top|_in1>>m5_align(@_in1, @_out)$reset_in;
         // Output is available if either input is available.
         $avail = /_top|_in1>>m5_align(@_in1, @_out)$avail ||
                  /_top|_in2>>m5_align(@_in2, @_out)$avail;
         ?$avail
            m5_out_trans
         m5_out_trans_ind   $ANY = /_top|_in1>>m5_align(@_in1, @_out)$avail ? /_top|_in1/_trans>>m5_align(@_in1, @_out)$ANY :
                                                                          /_top|_in2['']m5_in2_trans>>m5_align(@_in2, @_out)$ANY;
   m5_pop_trans(in2_trans)
   m5_pop_trans(out_trans)

// arb2, with merged |pipe@stage scope args.
\TLV arb2_v2(/_top, _in1_scope, _in2_scope, _out_scope, $_reset1)
   m5+arb2(
      /_top, m5_split_stage(_in1_scope), m5_split_stage(_in2_scope), m5_split_stage(_out_scope), m5_scope_trans(_in1_scope), $_reset1, m5_scope_trans(_in2_scope), m5_scope_trans(_out_scope))


// A 2-way-forked flow to an "opportunistic" path (could be a bypass) and a "safe" path. An available transaction
// at the input will follow the opportunistic path if not blocked and the "ok" condition is true.
// Otherwise, the transaction will be allowed to follow the "safe" path (if not blocked).
// |_opp_out@_opp_out and |_safe_out@_safe_out are aligned with |_in@_in.
// Deprecated as an export. Internal use only. (Use opportunistic_flow_v2.)
\TLV opportunistic_flow(/_top, |_in, @_in, |_opp_out, @_opp_out, $_opp_ok, |_safe_out, @_safe_out, /_trans, $_reset, /_opp_out_trans, /_safe_out_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_opp_out, @_opp_out, |_safe_out, @_safe_out'], $_reset)
   m5_push_trans(opp_out_trans, $#, 11, /_opp_out_trans, /_trans)
   m5_push_trans(safe_out_trans, $#, 12, /_safe_out_trans, /_trans)
   |_opp_out
      @_opp_out
         $avail = /_top|_in>>m5_align(@_in, @_opp_out)$avail &&
                  /_top|_in>>m5_align(@_in, @_opp_out)$_opp_ok;
         $reset = /_top|_in>>m5_align(@_in, @_opp_out)$reset_in;
         ?$avail
            m5_opp_out_trans
         m5_opp_out_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_opp_out)$ANY;
   |_safe_out
      @_safe_out
         $avail = /_top|_in>>m5_align(@_in, @_safe_out)$avail &&
                  (! /_top|_in>>m5_align(@_in, @_safe_out)$_opp_ok ||
                   /_top|_opp_out>>m5_align(@_opp_out, @_safe_out)$blocked);
         $reset = /_top|_in>>m5_align(@_in, @_safe_out)$reset_in;
         ?$avail
            m5_safe_out_trans
         m5_safe_out_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_safe_out)$ANY;
   |_in
      @_in
         // Blocked if not taking the opportunistic path and the safe path is blocked.
         $blocked = (! $_opp_ok ||
                     /_top|_opp_out>>m5_align(@_opp_out, @_in)$blocked) &&
                    /_top|_safe_out>>m5_align(@_safe_out, @_in)$blocked;
   m5_pop_trans(opp_out_trans)
   m5_pop_trans(safe_out_trans)

// opportunistic_flow, with merged |pipe@stage scope args.
\TLV opportunistic_flow_v2(/_top, _in_scope, _opp_out_scope, $_opp_ok, _safe_out_scope, $_reset)
   m5+opportunistic_flow(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_opp_out_scope), $_opp_ok, m5_split_stage(_safe_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_opp_out_scope), m5_scope_trans(_safe_out_scope))


// A 1-in 1-out "avail/blocked" combinational flow component whose output is simply the input
// with the transaction unconditioned.
// This is useful for phase-based logic which isn't fully ironed-out yet, and currently
// requires clock enables to be driven a cycle before they the consuming clock edge.
// This macro can be used to uncondition the input transaction to phase-based flow logic.
// Deprecated as an export. Internal use only. (Use uncondition_flow_v2.)
\TLV uncondition_flow(/_top, |_in, @_in, |_out, @_out, /_trans, $_reset, /_out_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out, @_out'], $_reset)
   m5_push_trans(out_trans, $#, 8, /_out_trans, /_trans)
   |_in
      @_in
         $blocked = /_top|_out>>m5_align(@_out, @_in)$blocked;
   |_out
      @_out
         $avail = /_top|_in>>m5_align(@_in, @_out)$avail;
         $reset = /_top|_in>>m5_align(@_in, @_out)$reset_in;
         m5_out_trans
      m5_out_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_out)$ANY;
   m5_pop_trans(out_trans)

// uncondition_flow, with merged |pipe@stage scope args.
\TLV uncondition_flow_v2(/_top, _in_scope, _out_scope, $_reset)
   m5+uncondition_flow(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_out_scope))

      
// A 1-in 1-out "avail/blocked" combinational flow component that, in default usage, does nothing but rename pipeline/stage.
// It can also:
//   o cuts backpressure connection
//   o add extra backpressure
// Args (non-standard ones):
//   $_block_expr: An expression in |_in@_in to:
//      ['']: default behavior (input and output are identical with identical backpressure)
//      ['&& 1'b0']: cut downstream backpressure because it must be 1'b0. (Use this exact string to enable assertion.)
//      ['|| ! $ready']: to introduce backpressure.
//      ['&& 1'b0) || (! $ready']: to do both
// Deprecated as an export. Internal use only. (Use connect_v2.)
\TLV connect(/_top, |_in, @_in, |_out, @_out, /_trans, $_reset, $_block_expr, /_out_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out, @_out'], $_reset)
   m5_push_trans(out_trans, $#, 9, /_out_trans, /_trans)
   |_in
      @_in
         $blocked = (/_top|_out>>m5_align(@_out, @_in)$blocked $_block_expr);
         $out_avail = $avail && ! ((1'b0 $_block_expr));
   |_out
      @_out
         m4_ifelse(['$_block_expr'], ['&& 1'b0'], ['assert property (@(posedge *clk) *reset || ! $blocked) else \$error("connect: Expected no backpressure (given block_expr && 1'b0).");'])
         $avail = /_top|_in>>m5_align(@_in, @_out)$out_avail;
         $reset = /_top|_in>>m5_align(@_in, @_out)$reset_in;
         ?$avail
            m5_out_trans
         m5_out_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_out)$ANY;
   m5_pop_trans(out_trans)

// connect, with merged |pipe@stage scope args.
\TLV connect_v2(/_top, _in_scope, _out_scope, $_reset, $_block_expr)
   m5+connect(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, ['$_block_expr'], m5_scope_trans(_out_scope))


// A 2-way-forked flow macro. Two control input signals $_out0/1_ok (in |_in@0) specify which paths
// may be taken. Any values are legal and are dont-care for an invalid input transaction.
// |_out0 is favored if both are permitted. $blocked propagates appropriately.
// Deprecated as an export. Internal use only. (Use fork_v2.)
\TLV fork(/_top, |_in, @_in, $_out0_ok, |_out0, @_out0, $_out1_ok, |_out1, @_out1, /_trans, $_reset, /_out0_trans, /_out1_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out0, @_out0, |_out1, @_out1'], $_reset)
   m5_push_trans(out0_trans, $#, 12, /_out0_trans, /_trans)
   m5_push_trans(out1_trans, $#, 13, /_out1_trans, /_trans)
   |_out0
      @_out0
         $avail = /_top|_in>>m5_align(@_in, @_out0)$avail &&
                  /_top|_in>>m5_align(@_in, @_out0)$_out0_ok;
         $reset = /_top|_in>>m5_align(@_in, @_out0)$reset_in;
         ?$avail
            m5_out0_trans
         m5_out0_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_out0)$ANY;
   |_out1
      @_out1
         $avail = /_top|_in>>m5_align(@_in, @_out1)$avail &&
                  /_top|_in>>m5_align(@_in, @_out1)$_out1_ok &&
                  ! /_top|_out0>>m5_align(@_out0, @_out1)$avail;
         $reset = /_top|_in>>m5_align(@_in, @_out1)$reset_in;
         ?$avail
            m5_out1_trans
         m5_out1_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_out1)$ANY;
   |_in
      @_in
         $blocked = (/_top|_out0>>m5_align(@_out0, @_in)$blocked || ! $_out0_ok) &&
                    (/_top|_out1>>m5_align(@_out1, @_in)$blocked || ! $_out1_ok);
   m5_pop_trans(out0_trans)
   m5_pop_trans(out1_trans)

// fork, with merged |pipe@stage scope args.
\TLV fork_v2(/_top, _in_scope, $_out0_ok, _out0_scope, $_out1_ok, _out1_scope, $_reset)
   m5+fork(
      /_top, m5_split_stage(_in_scope), $_out0_ok, m5_split_stage(_out0_scope), $_out1_ok, m5_split_stage(_out1_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_out0_scope), m5_scope_trans(_out1_scope))


// A 1-in 1-out "avail/blocked" combinational flow component that is able to drop transactions.
// |_in@_in$drop must be provided to do so (?$avail). ($drop = 1'b0 is equivalent to m5+connect macro.)
// If $drop, |_in@_in$blocked == 0 and |_out@_out$avail == 0.
// Deprecated as an export. Internal use only. (Use drop_flow_v2.)
\TLV drop_flow(/_top, |_in, @_in, |_out, @_out, /_trans, $_reset, /_out_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out, @_out'], $_reset)
   m5_push_trans(out_trans, $#, 8, /_out_trans, /_trans)
   |_in
      @_in
         $blocked = /_top|_out>>m5_align(@_out, @_in)$blocked && ! $drop;
   |_out
      @_out
         $avail = /_top|_in>>m5_align(@_in, @_out)$avail &&
                  ! /_top|_in>>m5_align(@_in, @_out)$dropped;
         $reset = /_top|_in>>m5_align(@_in, @_out)$reset_in;
         ?$avail
            m5_out_trans
         m5_out_trans_ind   $ANY = /_top|_in/_trans>>m5_align(@_in, @_out)$ANY;
   m5_pop_trans(out_trans)
      

// drop_flow, with merged |pipe@stage scope args.
\TLV drop_flow_v2(/_top, _in_scope, _out_scope, $_reset)
   m5+drop_flow(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_out_scope))

//========================================
//
// 1-In 1-Out Flow Components
//


// A backpressured flop or latch stage.
//
// This provides a backpressure interfaces for one upstream and one downstream component.
//
// For flop-based usage:
//
// |in_pipe@in_stage$ANY
//    -----+
//         |
//  =======|===========================
//         |
//         |  |\  +--+
//         +--| | |  |
//            | |-|  |-+
//         +--| | |/\| |
//         |  |/  +--+ |
//         |           |  |out_pipe@out_stage$ANY
//         +-----------+----
//
// Input interface:
//   |_in_pipe
//      @_in_stage  (minus a phase for SELF)
//         $avail         // A transaction is available for consumption.
//         ?$avail
//            $ANY        // input transaction
//   |_out_pipe
//      @_out_stage
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output signals:
//   |_in_pipe
//      @_in_stage
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//         $accepted = $avail && ! $blocked
//   |_out_pipe
//      @_out_stage - 1  // Generally for use in @_out_stage.
//         $avail         // A transaction is available for consumption.
//                        // (Actually, @out_stage-1, but expect consumption in @out_stage.)
//      @_out_stage - 1 + #_data_delay // Generally for use in @_out_stage + #_data_delay.
//         ?$avail
//            $ANY        // Output transaction
//
// This macro also supports SELF (Synchronous ELastic Flow) pipelines that are latch-based pipelines
// with backpressure at every phase.
// In this case, the input stage is the cycle feeding the recirculation, and the output stage is
// the cycle of the recirculation + 1.  Input and output stages are L for B-phase stages.
// These additional optional parameters exist to support it:
//   b_latch:           1 for a SELF stage that is recirculating across a  B-latch (0 default).
//   a_latch:           1 for a SELF stage that is recirculating across an A-latch (0 default).
// Internals:
//   pre_latch_phase:             'L' for A-latch stage.
//   post_latch_phase:            'L' for B-latch stage.
// Deprecated as an export. Internal use only. (Use bp_stage_v2.)
\TLV bp_stage(/_top, |_in_pipe, @_in_stage, |_out_pipe, @_out_stage, /_trans, #_b_latch, #_a_latch, $_reset, #_data_delay, /_out_trans)
   m5_push_var(b_latch, m4_ifelse(#_b_latch, 1, 1, 0))
   m5_push_var(a_latch, m4_ifelse(#_a_latch, 1, 1, 0))
   m5_push_var(pre_latch_phase, m4_ifelse(m5_a_latch, 1, L,))
   m5_push_var(post_latch_phase, m5_if_eq(m5_b_latch, 1, L, ['']))
   m5_push_trans(out_trans, $#, 11, /_out_trans, /_trans)
   m5_push_var(data_delay, m5_if_eq(#_data_delay, [''], 0, #_data_delay))
   m5+flow_interface(/_top, [' |_in_pipe, @_in_stage'], [' |_out_pipe, @_out_stage'], $_reset)
   |_out_pipe
      @m5_stage_calc(@_out_stage - m5_b_latch <<1)['']m5_post_latch_phase
         $reset = /_top|_in_pipe>>m5_align(@_in_stage, @_out_stage <<1)$reset_in;
         
         $avail = $reset ? 1'b0 :
                           (>>1$avail && >>1$blocked) ||  // Recirc'ed or
                           // Above is recomputation of $recirc to avoid a flop.
                           // For SELF, its in the same stage, and is redundant computation.
                           /_top|_in_pipe>>m5_align(@_in_stage, @_out_stage<<1)$avail; // Incoming available
         //$first_avail = $avail && ! >>1$blocked;  // Transaction is newly available.
      @m5_stage_calc(@_out_stage<<1>>m5_data_delay)m5_pre_latch_phase
         ?$avail  // Physically, $first_avail && *reset_b for functional gating in
                  // place of recirculation.
            m5_out_trans
         m5_out_trans_ind   $ANY =
         m5_out_trans_ind      |_out_pipe>>1$recirc ? >>1$ANY
         m5_out_trans_ind                           : /_top|_in_pipe/_trans>>m5_align(@_in_stage, @_out_stage - 1)$ANY;
      @m5_stage_calc(@_out_stage - m5_b_latch)['']m5_post_latch_phase
         $recirc = $avail && $blocked;  // Available transaction that is blocked; must recirc.
   |_in_pipe
      @m5_stage_calc(@_in_stage - m5_b_latch)['']m5_post_latch_phase
         $blocked = /_top|_out_pipe>>m5_align(@_out_stage, @_in_stage)$recirc;
         // This trans is blocked (whether valid or not) if the next stage is recirculating.
   m5_pop(b_latch)
   m5_pop(a_latch)
   m5_pop(pre_latch_phase)
   m5_pop(post_latch_phase)
   m5_pop_trans(out_trans)
   m5_pop(data_delay)

// bp_stage, with merged |pipe@stage scope args.
\TLV bp_stage_v2(/_top, _in_scope, _out_scope, #_b_latch, #_a_latch, $_reset, #_data_delay)
   m5+bp_stage(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), #_b_latch, #_a_latch, $_reset, #_data_delay, m5_scope_trans(_out_scope))



// A backpressured pipeline, chaining N bp_stage's.
// This is an older version of bp_pipeline_v2 where stage names, including input and output
// stages, are all based on the same root name.
\TLV bp_pipeline(/_top, |_name, #_first_stage, #_last_stage, /_trans, $_reset, #_data_delay)
   m4_forloop(['m4_stage'], #_first_stage, #_last_stage, ['
   m5+bp_stage(/_top, |_name['']m4_stage, @1, |_name['']m5_calc(m4_stage + 1), @1, /_trans, 0, 0, $_reset, #_data_delay)
   '])



// -------------------------
// Stall Pipeline
//

// One cycle of a stall pipeline.
//   /_top:                 eg: ['/top']
//   |_in/out_pipe, @_in/out_stage: The pipeline and stage of the input (A-phase) stage
//                          and the output stage.
//
// This creates recirculation for a transaction going from |_in_pipe to |_out_pipe,
// where |_in_pipe@_in_stage is one cycle from |_out_pipe@_out_stage without backpressure.
//
// Currently, this uses recirculation, but it is intended to be modified to use flop enables
// to hold the transactions.
//
// Input interface:
//   |_in_pipe
//      @_in_stage
//         $reset         // A reset signal.
//         $avail         // A transaction is available for consumption.
//         ?avail
//            /_trans
//               $ANY     // input transaction
//   |_out_pipe
//      @_out_stage
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output signals:
//   |_in_pipe
//      @_in_stage
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//   |_out_pipe
//      @_out_stage
//         $reset         // The reset signal (from input pipeline).
//         $avail         // A transaction is available for consumption.
//         ?avail
//            /_trans
//               $ANY     // Output transaction
//
// Deprecated as an export. Internal use only. (Use stall_stage_v2.)
\TLV stall_stage(/_top, |_in_pipe, @_in_stage, |_out_pipe, @_out_stage, /_trans, $_reset, /_out_trans)
   m5+flow_interface(/_top, [' |_in_pipe, @_in_stage'], [' |_out_pipe, @_out_stage'], $_reset)
   m5_push_trans(out_trans, $#, 8, /_out_trans, /_trans)
   |_in_pipe
      @_in_stage
         $blocked = /_top|_out_pipe>>m5_align(@_out_stage, @_in_stage)$blocked;
   |_out_pipe
      @_out_stage
         // Propagate $reset to next stage with no delay (may create timing pressure,
         //   but similar to reverse path for $blocked).
         $reset = /_top|_in_pipe>>m5_align(@_in_stage, @_out_stage)$reset_in;
         
         $avail = $reset      ? 1'b0 :
                  >>1$blocked ? >>1$avail :
                                /_top|_in_pipe>>m5_align(@_in_stage >> 1, @_out_stage)$avail;
         ?$avail
            m5_out_trans
         m5_out_trans_ind   $ANY = |_out_pipe>>1$blocked ? >>1$ANY : /_top|_in_pipe/_trans>>m5_align(@_in_stage >> 1, @_out_stage)$ANY;
   m5_pop_trans(out_trans)

// stall_stage, with merged |pipe@stage scope args.
\TLV stall_stage_v2(/_top, _in_scope, _out_scope, $_reset)
   m5+stall_stage(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_out_scope))


// A Stall Pipeline.
//
// Input interface:
//   |_name#_first_stage
//      @0
//         $reset         // A reset signal.
//         $avail         // A transaction is available for consumption.
//         ?trans_valid = $avail && ! $blocked
//            /trans
//               $ANY     // input transaction.
//   |_name#_last_stage
//      @0
//         $blocked       // The stall signal.
// Output signals:
//   |_in_pipe
//      @0
//         $blocked       // Identical to the stall signal.
//   |_name#_last_stage
//      @0
//         $reset         // The reset signal from the input pipeline.
//         $avail         // A transaction is available for consumption.
//         $trans_valid   // The transaction is valid.
//         ?$trans_valid
//            /trans
//               $ANY
//
\TLV stall_pipeline(/_top, |_name, #_first_stage, #_last_stage, /_trans, $_reset)
   m4_forloop(['m4_stage'], #_first_stage, #_last_stage, ['
   m5+stall_stage(/_top, |_name['']m4_stage, @1, |_name['']m5_calc(m4_stage + 1), @1, /_trans, $_reset)
   '])
   //


// -------------------------
// FIFOs
//

// A simple flop-based FIFO with entry-granular clock gating.
// Note: Simulation is less efficient due to the explicit clock gating.
//
// m5+flop_fifo_v2(top, in_pipe, in_stage, out_pipe, out_stage, #_depth, /_trans, #_high_water, $_reset)
//
// Input interface:
//   |in_pipe
//      @in_stage
//         $reset         // A reset signal.
//         $avail         // A transaction is available for consumption.
//         $trans_valid   // = $avail && ! $blocked;
//         ?$trans_valid
//            $ANY        // Input transaction (under trans if non-empty)
//   |out_pipe
//      @out_stage
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output interface:
//   |in_pipe
//      @in_stage
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//   |out_pipe
//      @out_stage
//         $avail         // A transaction is available for consumption.
//         $trans_valid = $avail && ! $blocked
//      @out_stage
//         ?$trans_valid
//            $ANY        // Output transaction (under trans if given)
//
// Three interfaces are available for backpressure.  The interface above shows the $blocked interface, but
// any of the three may be used:
//   1) $blocked: Backpressure within a cycle.
//   2) $full or $ValidCount: Reflect a high-water mark that can be used as backpressure.
//      Useful for sources that are not aware of other possible sources filling the FIFO.
//   3) |out_pipe$trans_valid: Can be used to track credits for the FIFO.  See m4_credit_counter(..).
//
// The head and tail "pointers" are maintained in the following state.  Below shows allocation of 4 entries
// followed by deallocation of 4 entries in a 4-entry FIFO.  The valid mask for the entries is $state
// modified by $two_valid, which extends the $state mask by an entry.  This technique uses n+(n log2) state bits (vs.
// (n log2)*2 for pointers or n*2 for decoded pointers).  It does not require decoders for read/write.
//
// $ValidCount 012343210
//          /0 011110000
//   $state< 1 000111000
//          |2 000011100
//          \3 000000010
//  $two_valid 001111100
// Computed:
//      $empty 100000001
//       $full 000010000  (Assuming default m4_high_water.)
//
// Fifo bypass goes through a mux with |in_pipe@in_at aligned to |out_pipe@out_at.
// Deprecated as an export. Internal use only. (Use flop_fifo_v3.)
\TLV flop_fifo_v2(/_top,|_in_pipe,@_in_at,|_out_pipe,@_out_at,#_depth,/_trans,#_high_water, $_reset, /_out_trans)
   m5+flow_interface(/_top, [' |_in_pipe, @_in_at'], [' |_out_pipe, @_out_at'], $_reset)
   m5_push_var(ptr_width, \$clog2(#_depth))
   m5_push_var(counter_width, \$clog2((#_depth)+1))
   m5_push_var(bypass_align, m5_align(@_out_at, @_in_at))
   m5_push_var(reverse_bypass_align, m5_align(@_in_at,@_out_at))
   m5_push_var(trans_ind, m5_if_eq(/_trans, [''], [''], ['   ']))
   m5_push_trans(out_trans, $#, 10, /_out_trans, /_trans)
   //   @0
   \SV_plus
      localparam bit [m5_counter_width-1:0] full_mark_['']m4_plus_inst_id = #_depth - m4_ifelse(#_high_water, [''], 0, ['#_high_water']);
   // FIFO Instantiation
   // Hierarchy declarations
   |_in_pipe
      /entry[m5_calc((#_depth)-1):0]
   |_out_pipe
      /entry[m5_calc((#_depth)-1):0]
   |_in_pipe
      @_in_at
         $out_blocked = /_top|_out_pipe>>m5_bypass_align$blocked;
         $blocked = >>1$full && $out_blocked;
         `BOGUS_USE($blocked)   // Not required to be consumed elsewhere.
         $would_bypass = >>1$empty;
         $bypass = $would_bypass && ! $out_blocked;
         $push = $accepted && ! $bypass;
         $grow   =   $accepted &&   $out_blocked;
         $shrink = ! $avail && ! $out_blocked && ! >>1$empty;
         $valid_count[m5_counter_width-1:0] = $reset ? '0
                                                     : >>1$valid_count + (
                                                          $grow   ? { {(m5_counter_width-1){1'b0}}, 1'b1} :
                                                          $shrink ? '1
                                                                  : '0
                                                       );
         // At least 2 valid entries.
         //$two_valid = | $ValidCount[m4_counter_width-1:1];
         // but logic depth minimized by taking advantage of prev count >= 4.
         $two_valid = | >>1$valid_count[m5_counter_width-1:2] || | $valid_count[2:1];
         // These are an optimization of the commented block below to operate on vectors, rather than bits.
         // TODO: Keep optimizing...
         {/entry[*]$$prev_entry_was_tail} = {/entry[*]>>1$reconstructed_is_tail\[m5_calc(#_depth-2):0], /entry[m5_calc(#_depth-1)]>>1$reconstructed_is_tail} /* circular << */;
         {/entry[*]$$push} = {#_depth{$push}} & /entry[*]$prev_entry_was_tail;
         /entry[*]
            // Replaced with optimized versions above:
            // $prev_entry_was_tail = /entry[(entry+(m4_depth)-1)%(m4_depth)]>>1$reconstructed_is_tail;
            // $push = |_in_pipe$push && $prev_entry_was_tail;
            $valid = (>>1$reconstructed_valid && ! /_top|_out_pipe/entry>>m5_bypass_align$pop) || $push;
            $is_tail = |_in_pipe$accepted ? $prev_entry_was_tail  // shift tail
                                            : >>1$reconstructed_is_tail;  // retain tail
            $state = |_in_pipe$reset ? 1'b0
                                       : $valid && ! (|_in_pipe$two_valid && $is_tail);
      @m5_stage_calc(@_in_at>>1)
         $empty = ! $two_valid && ! $valid_count[0];
         $full = ($valid_count == full_mark_['']m4_plus_inst_id);  // Could optimize for power-of-two depth.
      /entry[*]
         @m5_stage_calc(@_in_at>>1)
            $prev_entry_state = /entry[(entry+(#_depth)-1)%(#_depth)]$state;
            $next_entry_state = /entry[(entry+1)%(#_depth)]$state;
            $reconstructed_is_tail = (  /_top|_in_pipe$two_valid && (!$state && $prev_entry_state)) ||
                                     (! /_top|_in_pipe$two_valid && (!$next_entry_state && $state)) ||
                                     (|_in_pipe$empty && (entry == 0));  // need a tail when empty for push
            $is_head = $state && ! $prev_entry_state;
            $reconstructed_valid = $state || (/_top|_in_pipe$two_valid && $prev_entry_state);
      // Write data
   |_in_pipe
      @_in_at
         /entry[*]
               //?$push
               //   $aNY = |m4_in_pipe['']m4_trans$ANY;
            /_trans
         m5_trans_ind   $ANY = /entry$push ? /_top|_in_pipe['']/_trans$ANY : >>1$ANY /* RETAIN */;
      // Read data
   |_out_pipe
      @_out_at
            ///$pop  = ! /m4_top|m4_in_pipe>>m4_align(m4_in_at + 1, m4_out_at)$empty && ! $blocked;
         /entry[*]
            $is_head = /_top|_in_pipe/entry>>m5_align(@_in_at + 1, @_out_at)$is_head;
            $pop  = $is_head && ! |_out_pipe$blocked;
            /read_masked
               /_trans
            m5_trans_ind   $ANY = /entry$is_head ? /_top|_in_pipe/entry['']/_trans>>m5_align(@_in_at + 1, @_out_at)$ANY /* $aNY */ : '0;
            /accum
               /_trans
            m5_trans_ind   $ANY = ((entry == 0) ? '0 : /entry[(entry+(#_depth)-1)%(#_depth)]/accum['']/_trans$ANY) |
                             /entry/read_masked['']/_trans$ANY;
         /head
            $avail = |_out_pipe$avail;
            ?$avail
               /_trans
            m5_trans_ind   $ANY = /_top|_out_pipe/entry[(#_depth)-1]/accum['']/_trans$ANY;
   // Bypass
   |_out_pipe
      @_out_at
         // Available output.  Sometimes it's necessary to know what would be coming to determined
         // if it's blocked.  This can be used externally in that case.
         /fifo_head
            $avail = |_out_pipe$avail;
            ?$avail
               /_trans
            m5_trans_ind   $ANY = /_top|_in_pipe>>m5_reverse_bypass_align$would_bypass
            m5_trans_ind                ? /_top|_in_pipe['']/_trans>>m5_reverse_bypass_align$ANY
            m5_trans_ind                : |_out_pipe/head['']/_trans$ANY;
         $avail = ! /_top|_in_pipe>>m5_reverse_bypass_align$would_bypass || /_top|_in_pipe>>m5_reverse_bypass_align$avail;
         $trans_valid = $avail && ! $blocked;
         ?$trans_valid
            m5_out_trans
         m5_out_trans_ind   $ANY = |_out_pipe/fifo_head['']/_trans$ANY;
         
         // Deliver reset.
         $reset = /_top|_in_pipe>>m5_reverse_bypass_align$reset_in;

   m5_pop(ptr_width)
   m5_pop(counter_width)
   m5_pop(bypass_align)
   m5_pop(reverse_bypass_align)
   m5_pop(trans_ind)
   m5_pop_trans(out_trans)
   /** Alternate code for pointer indexing.  Replaces $ANY expression above.

   // Hierarchy
   |m4_in_pipe
      /entry2[(m4_depth)-1:0]

   // Head/Tail ptrs.
   |m4_in_pipe
      @m4_in_at
         >>1$WrPtr[m5_ptr_width-1:0] =
             $reset       ? '0 :
             $trans_valid ? ($WrPtr == (m4_depth - 1))
                              ? '0
                              : $WrPtr + {{(m5_ptr_width-1){1'b0}}, 1'b1} :
                            $RETAIN;
   |m4_out_pipe
      @m4_out_at
         >>1$RdPtr[m5_ptr_width-1:0] =
             /m4_top|m4_in_pipe>>m5_reverse_bypass_align$reset
                          ? '0 :
             $trans_valid ? ($RdPtr == (m4_depth - 1))
                              ? '0
                              : $RdPtr + {{(m5_ptr_width-1){1'b0}}, 1'b1} :
                            $RETAIN;
   // Write FIFO
   |m4_in_pipe
      @m4_in_at
         $dummy = '0;
         ?$trans_valid
            // This doesn't work because SV complains for FIFOs in replicated context that
            // there are multiple procedures that assign the signals.
            // Array writes can be done in an SV module.
            // The only long-term resolutions are support for module generation and use
            // signals declared within for loops with cross-hierarchy references in SV.
            // TODO: To make a simulation-efficient FIFO, use DesignWare.
            {/entry2[$WrPtr]$$ANY} = $ANY;
   // Read FIFO
   |m4_out_pipe
      @m4_out_at
         /read2
            $trans_valid = |m4_out_pipe$trans_valid;
            ?$trans_valid
               $ANY = /m4_top|m4_in_pipe/entry2[|m4_out_pipe$RdPtr]>>m5_reverse_bypass_align$ANY;
            `BOGUS_USE($dummy)
         ?$trans_valid
            $ANY = /read2$ANY;
   **/
m4_unsupported(['m4_flop_fifo'], 1)

// flop_fifo_v2, with merged |pipe@stage scope args.
\TLV flop_fifo_v3(/_top, _in_scope, _out_scope, #_depth, #_high_water, $_reset)
   m5+flop_fifo_v2(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), #_depth, m5_scope_trans(_in_scope), #_high_water, $_reset, m5_scope_trans(_out_scope))


// A FIFO using simple_bypass_fifo.
// Requires include "simple_bypass_fifo.sv".
//
// The interface is identical to m4_flop_fifo, above, except that data width must be provided explicitly.
//
// Args:
//   /_top, |_in, @_in, |_out, @_out, #_depth, #_width: as one would expect.
//   /_trans: hierarchy for transaction, eg: ['/flit'] or ['']
//   #_high_water: Default to 0.  Number of additional entries beyond full.
//   $_reset: As is standard for flow components.
//   _direct_backpressure: Default to 0. 1 to unblock input on the same cycle as unblocked output.
// Deprecated as an export. Internal use only. (Use simple_bypass_fifo_v3.)
\TLV simple_bypass_fifo_v2(/_top, |_in, @_in, |_out, @_out, #_depth, #_width, /_trans, #_high_water, $_reset, _direct_backpressure, /_out_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out, @_out'], $_reset)
   m5_push_trans(out_trans, $#, 12, /_out_trans, /_trans)
   |_in
      /_trans
      @_in
         m4_ifelse(_direct_backpressure, 1, ['$out_blocked = /_top|_out>>m5_align(@_out, @_in)$blocked;'])
         $blocked = (/_top|_in/fifo>>m5_align(@_out, @_in)$cnt >= m5_calc(#_depth - m4_ifelse(#_high_water, [''], 0, #_high_water)))m4_ifelse(_direct_backpressure, 1, [' && $out_blocked']);
         // Block the input based on last cycle's awareness of fullness, so there's no same-cycle path from $out_blocked to $blocked.
         // So, $block if $cnt (reflecting push/pop last cycle) is at or above the high water mark and .
         /fifo
            simple_bypass_fifo #(.WIDTH(#_width), .DEPTH(#_depth))
               fifo(.clk(clk), .reset(|_in$reset_in),
                    .push(|_in$accepted),
                    .data_in(|_in/_trans$ANY),
                    .pop(/_top|_out>>m5_align(@_out, @_in)$accepted),
                    .data_out(/_top|_out['']m5_out_trans>>m5_align(@_out, @_in)$$ANY),
                    .cnt($$cnt[\$clog2(#_depth + 1)-1:0]));
   |_out
      m5_out_trans
      @_out
         $avail = /_top|_in/fifo>>m5_align(@_in, @_out)$cnt != '0 || /_top|_in>>m5_align(@_in, @_out)$avail;
         $reset = /_top|_in>>m5_align(@_in, @_out)$reset_in;
   m5_pop_trans(out_trans)

// simple_bypass_fifo_v2, with merged |pipe@stage scope args.
\TLV simple_bypass_fifo_v3(/_top, _in_scope, _out_scope, #_depth, #_width, #_high_water, $_reset, _direct_backpressure)
   m5+simple_bypass_fifo_v2(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), #_depth, #_width, m5_scope_trans(_in_scope), #_high_water, $_reset, _direct_backpressure, m5_scope_trans(_out_scope))



// A FIFO with virtual channels.
// Requires include of https://github.com/stevehoover/tlv_lib/blob/master/fundamentals_lib.tlv (for m5+select).
// VC copies of m5+flop_fifo, which drain based on a priority assigned to each VC.
// Data should arrive early in |in_pipe@in_stage, or in the stage prior.  It can be
// available on the output early in |out_pipe@out_stage or late the cycle before,
// determined by bypass_at.
// The FIFOs feed into a speculative pre-selected flit.  The
// pre-selected flit remains in the corresponding m5+flop_fifo until it is accepted
// externally, so the selection is non-blocking.  The pre-selected flit will be
// bumped by a higher-priority flit (but not an equal priority flit).
//
// Parameters begin as with m4_flop_fifo:
// m5+vc_flop_fifo_v2(top, in_pipe, in_at, out_pipe, out_at, depth, trans, vc_range, prio_range [, bypass_at [, high_water]])

// Input interface:
//    |in_pipe
//       @in_stage  // (or cycle prior if bypass_stage requires it)
//          $reset         // A reset signal.
//          ?$trans_valid  // (| /vc[*]$vc_trans_valid)
//             $ANY        // Input transaction (under trans if non-empty)
//    /vc[*]
//       |in_pipe
//          @in_stage
//             $vc_trans_valid
//       |out_pipe
//          @out_stage-1
//             $has_credit    // Credit is available for this VC (or by other means, it is okay to output this VC).
//             $Prio  // (config) the prio of each VC
// Output interface:
//   /vc[*]
//      |in_pipe
//         @in_stage
//            $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                           // and must recirculate.
//      |out_pipe
//         @bypass_stage
//            $vc_trans_valid// An indication of the outbound $vc (or use /top|out_pipe$trans_valid &&
//                                                                        /top|out_pipe/trans$vc).
//   |out_pipe
//      @bypass_stage
//         $trans_valid
//         ?$trans_valid
//            $ANY        // Output transaction (under trans if given)

// Backpressure ($blocked, $full, $ValidCount) signals are per /vc; $trans_valid is a singleton
// for input and output and reflects per-VC backpressure; $avail is not produced on
// output and should not be assigned externally for input.
//

// Deprecated as an export. Internal use only. (Use vc_flop_fifo_v3.)
\TLV vc_flop_fifo_v2(/_top, |_in_pipe, @_in_at, |_out_pipe, @_out_at, #_depth, /_trans, _vc_range, _prio_range, @_bypass_at_opt, #_high_water, $_reset, /_out_trans)
   // TODO: m5+flow_interface(/_top, [' |_in_pipe, @_in_at'], [' |_out_pipe, @_out_at'], $_reset)
   m5_push_var(bypass_at, m5_if_eq(@_bypass_at_opt, [''], @_out_at, @_bypass_at_opt))
   m5_push_var(arb_at, m5_stage_calc(@_out_at - 1))  // Arb and read VC FIFOs the stage before m4_out_at.
   m5_push_var(bypass_align, m5_align(@_out_at, @_in_at))
   m5_push_var(reverse_bypass_align, m5_align(@_in_at, @_out_at))
   m5_push_var(trans_ind, m5_if_eq(/_trans, [''], [''], ['   ']))
   m5_push_trans(out_trans, $#, 13, /_out_trans, /_trans)
   /vc[_vc_range]
      |_in_pipe
         @_in_at
            // Apply inputs to the right VC FIFO.
            //
            $reset = /_top|_in_pipe$reset;
            $trans_valid = $vc_trans_valid && ! /vc|_out_pipe>>m5_bypass_align$bypassed_fifos_for_this_vc;
            $avail = $trans_valid;
            ?$trans_valid
               /_trans
            m5_trans_ind   $ANY = /_top|_in_pipe['']/_trans$ANY;
      // Instantiate FIFO.  Output to stage (m4_out_at - 1) because bypass is m4_out_at.
      m5+flop_fifo_v2(/vc, |_in_pipe, @_in_at, |_out_pipe, @m5_arb_at, #_depth, /_trans, #_high_water)

   // FIFO select.
   //
   /vc[*]
      |_out_pipe
         @m5_arb_at
            $arbing = $avail && $has_credit;
            /prio[_prio_range]
               // Decoded priority.
               $Match <= #prio == |_out_pipe$Prio;
            // Mask of same-prio VCs.
            /other_vc[_vc_range]
               $SamePrio <= |_out_pipe$Prio == /vc[#other_vc]|_out_pipe$Prio;
               // Select among same-prio VCs.
               $competing = $SamePrio && /vc[#other_vc]|_out_pipe$arbing;
            // Select FIFO if selected within priority and this VC has the selected (max available) priority.
            $fifo_sel = m4_am_max(/other_vc[*]$competing, vc) && | (/prio[*]$Match & /_top/prio[*]|_out_pipe$sel);
               // TODO: Need to replace m4_am_max with round-robin within priority.
            $blocked = ! $fifo_sel;
         m5_bypass_at
            // Can bypass FIFOs?
            $can_bypass_fifos_for_this_vc = /vc|_in_pipe>>m5_reverse_bypass_align$vc_trans_valid &&
                                            /vc|_in_pipe>>m5_align(@_in_at + 1, @_out_at)$empty &&
                                            $has_credit;

            // Indicate output VC as per-VC FIFO output $trans_valid or could bypass in this VC.
            $bypassed_fifos_for_this_vc = $can_bypass_fifos_for_this_vc && ! /_top|_out_pipe$fifo_trans_avail;
            $vc_trans_valid = $trans_valid || $bypassed_fifos_for_this_vc;
            `BOGUS_USE($vc_trans_valid)  // okay to not consume this
   /prio[_prio_range]
      |_out_pipe
         @m5_arb_at
            /vc[_vc_range]
               // Trans available for this prio/VC?
               $avail_within_prio = /_top/vc|_out_pipe$avail &&
                                    /_top/vc|_out_pipe/prio$Match;
            // Is this priority available in FIFOs.
            $avail = | /vc[*]$avail_within_prio;
            // Select this priority if its the max available.
            $sel = m4_am_max(/prio[*]|_out_pipe$avail, prio);

   |_out_pipe
      @m5_arb_at
         $fifo_trans_avail = | /_top/vc[*]|_out_pipe$arbing;
         /fifos_out
            $fifo_trans_avail = |_out_pipe$fifo_trans_avail;
            /vc[_vc_range]
            m5+select($ANY, /_top, /vc, |_out_pipe['']/_trans, |_out_pipe, $fifo_sel, $ANY, $fifo_trans_avail)

         // Output transaction
         //

      m5_bypass_at
         // Incorporate bypass
         // Bypass if there's no transaction from the FIFOs, and the incoming transaction is okay for output.
         $can_bypass_fifos = | /_top/vc[*]|_out_pipe$can_bypass_fifos_for_this_vc;
         $trans_valid = $fifo_trans_avail || $can_bypass_fifos;
         ?$trans_valid
            m5_out_trans
         m5_out_trans_ind   $ANY = |_out_pipe$fifo_trans_avail ? |_out_pipe/fifos_out$ANY : /_top|_in_pipe['']/_trans>>m5_reverse_bypass_align$ANY;

   m5_pop(arb_at)
   m5_pop(bypass_align)
   m5_pop(reverse_bypass_align)
   m5_pop(trans_ind)
   m5_pop_trans(out_trans)
   m5_pop(bypass_at)
m4_unsupported(['m4_vc_flop_fifo'], 1)

// vc_flop_fifo_v2, with merged |pipe@stage scope args.
\TLV vc_flop_fifo_v3(/_top, _in_scope, _out_scope, #_depth, _vc_range, _prio_range, @_bypass_at_opt, #_high_water, $_reset)
   m5+vc_flop_fifo_v2(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), #_depth, m5_scope_trans(_in_scope), _vc_range, _prio_range, @_bypass_at_opt, #_high_water, $_reset, m5_scope_trans(_out_scope))


// Flow from /_scope and /_top/no_bypass to /bypass#_cycles that provides a value that bypasses up-to #_cycles
// from previous stages of /_scope any contain a $_valid $_src_tag matching $_tag, or /_top/no_bypass$_value otherwise.
\TLV bypass(/_top, #_cycles, /_scope, $_valid, $_src_tag, $_src_value, $_tag)
   /bypass#_cycles
      $ANY =
         // Bypass stages:
         m4_ifexpr(#_cycles >= 1, (/_scope>>1$_valid && (/_scope>>1$_src_tag == /_top$_tag)) ? /_scope>>1$_src_value :)
         m4_ifexpr(#_cycles >= 2, (/_scope>>2$_valid && (/_scope>>2$_src_tag == /_top$_tag)) ? /_scope>>2$_src_value :)
         m4_ifexpr(#_cycles >= 3, (/_scope>>3$_valid && (/_scope>>3$_src_tag == /_top$_tag)) ? /_scope>>3$_src_value :)
         /_top/no_bypass$ANY;


// A one-cycle skid buffer. This can be used to alleviate timing on backpressure ($blocked) between flow components.
// Backpressure is applied with a one-cycle delay, and if the downstream backpressures a valid transaction, the transaction
// is captured in the skid buffer which receives the packpressure immediately. The skid buffer does not add any latency
// to the flow.
// Args are typical flow component args.
// Deprecated as an export. Internal use only. (Use skid_buffer_v2.)
\TLV skid_buffer(/_top, |_in, @_in, |_out, @_out, /_trans, $_reset, /_out_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out, @_out'], $_reset)
   m5_push_var(trans_ind, m5_if_eq(/_trans, [''], [''], ['   ']))
   m5_push_trans(out_trans, $#, 8, /_out_trans, /_trans)
   |_in
      @m5_stage_calc(@_in<<1)
         $blocked = /_top|_in['']_skid<>0$avail;
   // Skid buffer, aligned the same as |_in with respect to |_out.
   |_in['']_skid
      @m5_stage_calc(@_in<<1)
         $blocked = /_top|_out>>m5_align(@_out>>1, @_in)$blocked;
         // Skid is available if input or skid was available last cycle and was blocked.
         $avail = (/_top|_in>>1$avail || >>1$avail) && $blocked;
      @_in
         ?$avail
            /_trans
         m5_trans_ind   $ANY = (|_in['']_skid>>1$avail && |_in['']_skid>>1$blocked) ? >>1$ANY : /_top|_in/_trans>>1$ANY;
   |_out
      @_out
         $avail = /_top|_in['']_skid>>m5_align(@_in, @_out)$avail || /_top|_in>>m5_align(@_in, @_out)$avail;
         $reset = /_top|_in>>m5_align(@_in, @_out)$reset_in;
         ?$avail
            m5_out_trans
         m5_out_trans_ind   $ANY = /_top|_in['']_skid>>m5_align(@_in, @_out)$avail ? /_top|_in['']_skid/_trans>>m5_align(@_in, @_out)$ANY :
                                                                        /_top|_in/_trans>>m5_align(@_in, @_out)$ANY;
   m5_pop(trans_ind)
   m5_pop_trans(out_trans)

// skid_buffer, with merged |pipe@stage scope args.
\TLV skid_buffer_v2(/_top, _in_scope, _out_scope, $_reset)
   m5+skid_buffer(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_out_scope))


// -------------------------------


// One cycle of a pipeline.
//
// The pipeline can be free-flowing (ff), backpressured (bp), or stalling (stall).
// Using this macro for pipelines provides backpressure interfaces for one upstream
// and one downstream component and enables the pipeline type to be modified easily.
//
//   /_top:              eg: ['/top']
//   |_in/out, @_in/out: The pipeline and stage of the input (A-phase) stage
//                          and the output stage.
//   #_data_delay: (opt) Data (transaction) muxing will be delayed by this number of stages.
//
// This creates recirculation for a transaction going from |_in to |_out,
// where |_in@_in is one cycle from |_out@_out without backpressure.
//
// Currently, this uses recirculation, but it is intended to be modified to use flop enables
// to hold the transactions.
//
// Input interface:
//   |_in
//      @_in
//         $reset         // A reset signal.
//         $avail         // A transaction is available for consumption.
//         ?avail
//            /_trans
//               $ANY     // input transaction
//   |_out
//      @_out
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output signals:
//   |_in
//      @_in
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//   |_out
//      @_out
//         $reset         // The reset signal (from input pipeline).
//         $avail         // A transaction is available for consumption.
//         ?avail
//            /_trans
//               $ANY     // Output transaction
//
// Deprecated as an export. Internal use only. (Use stage_v2.)
\TLV stage(type, /_top, |_in, @_in, |_out, @_out, /_trans, $_reset, #_data_delay, /_out_trans)
   m5_push_var(data_delay, m5_if_eq(#_data_delay, [''], 0, #_data_delay))
   m5_push_trans(out_trans, $#, 10, /_out_trans, /_trans)
   m5+flow_interface(/_top, [' |_in, @_in'], [' |_out, @_out'], $_reset)
   |_in
      @_in
         $blocked = /_top|_out>>m5_align(@_out, @_in)$recirc;
   |_out
      @m5_stage_calc(@_out<<1)
         // Avail if recirculating (recomputing $recirc to avoid early use) or incoming.
         $avail = >>1$reset   ? 1'b0 :
                  (m4_ifelse(type, ['bp'], ['>>1$avail && >>1$blocked'], type, ['stall'], ['>>1$blocked'], ['1'b0'])) ? >>1$avail :
                                /_top|_in>>m5_align(@_in>>1, @_out)$avail;
      @_out
         // TODO: Failing w/o assertion of $blocked??: m4_ifelse(type, ['ff'], ['m4_assert(! $blocked, ['"Free-flowing pipeline is backpressured by .../_top|_out@_out$blocked."'])'])
         // Propagate $reset to next stage with no delay (may create timing pressure,
         //   but similar to reverse path for $blocked).
         $reset = /_top|_in>>m5_align(@_in, @_out)$reset_in;
         
         $recirc = m4_ifelse(type, ['bp'], ['$avail && $blocked'], type, ['stall'], ['$blocked'], type, ['ff'], ['1'b0'], ['ERROR: bad type ']type);
      @m5_stage_calc(@_out<<1>>m5_data_delay)
         ?$avail
            m5_out_trans
         m5_out_trans_ind   $ANY = |_out>>1$recirc ? >>1$ANY : /_top|_in/_trans>>m5_align(@_in >> 1, @_out)$ANY;
   m5_pop(data_delay)
   m5_pop_trans(out_trans)

// stage, with merged |pipe@stage scope args.
\TLV stage_v2(type, /_top, _in_scope, _out_scope, $_reset, #_data_delay)
   m5+stage(
      type, /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, #_data_delay, m5_scope_trans(_out_scope))


// A backpressured, stalling, or free-flowing pipeline of zero or more stage.
//
// The pipeline can be free-flowing (ff), backpressured (bp), or stalling (stall).
// Using this macro for pipelines provides backpressure interfaces for one upstream
// and one downstream component and enables the pipeline type to be modified easily.
//
// Transaction functionality should be placed in |_in@_in, |_in['']_st@1, ..., |_out@_out .
//
// For backpressured and stall pipelines:
//   #_depth stages of recirculation MUXes are created in
//   |_in['']_st1@0, ..., |_out(@_out-1) of the upstream pipeline.
//
// Backpressure (|_out@_out$blocked input):
//
//   Free-flowing: $blocked is asserted to be 1'b0, and backpressure is cut off.
//
//   For backpressured, if there is any unoccupied stage, all prior stages will progress.
//   $blocked must be reflected combinationally on the input stage (|_in@_in$blocked) and
//   should be available early enough to pass through combinational logic that grows with
//   the depth of the pipeline.
//
//   For stalling, $blocked is directly connected to each recirculation mux. $blocked must
//   be available early enough to support its fanout.
//
// Input interface:
//   |_in
//      @1
//         $avail         // A transaction is available for consumption.
//         ?avail
//            $ANY        // input transaction.
//   |_out
//      @1
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output signals:
//   |_in
//      @0  // (for use in @1)
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//   |_out
//      @0  // (for use in @1)
//         $avail         // A transaction is available for consumption.
// Deprecated as an export. Internal use only. (Use pipe_v2.)
\TLV pipe(type, #_depth, /_top, |_in, @_in, |_out, @_out, /_trans, $_reset, #_data_delay, /_out_trans)
   m5_push_trans(out_trans, $#, 11, /_out_trans, /_trans)
   m5_if_eq_block(m5_calc(#_depth > 0), 1, ['
   m4_forloop(['m4_st'], 0, #_depth, ['
   m5+stage(type, /_top, m4_ifelse(m5_calc(m4_st == 0), 1, |_in, |_in['_st']m4_st), m4_ifelse(m5_calc(m4_st == 0), 1, @_in, @1), m4_ifelse(m5_calc((m4_st+1) == #_depth), 0, |_in['_st']m5_calc(m4_st+1), |_out), m4_ifelse(m5_calc(m4_st+1 == #_depth), 0, @1, @_out), /_trans, $_reset, #_data_delay, m4_ifelse(m5_calc(m4_st+1 == #_depth), 0, /_trans, m5_out_trans))
   '])'], ['
   m5+connect(/_top, |_in, @_in, |_out, @_out, /_trans, $_reset, m4_ifelse(type, ['ff'], ['&& 1'b0'], ['']), m5_out_trans)
   '])
   m5_pop_trans(out_trans)

// pipe, with merged |pipe@stage scope args.
\TLV pipe_v2(type, #_depth, /_top, _in_scope, _out_scope, $_reset, #_data_delay)
   m5+pipe(
      type, #_depth, /_top, m5_split_stage(_in_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, #_data_delay, m5_scope_trans(_out_scope))




//========================================
//
// N-to-1 Flow Components
//



//========================================
//
// 1-to-N Flow Components
//



//========================================
//
// N-to-N Flow Components
//


// A simple ring.
// Changes in _v2:
//   - /_trans is required
//   - other optional arguments are removed
//
// Creates N ring stops, where a transaction can be injected into the ring (if not blocked) at any
// ring stop, destined for any other stop. The transaction is a simple TLV transaction. It traverses
// the ring from index 0 to N-1 continuing back to 0, one ring stop each cycle, until it reaches
// its destination. Destinations must accept the transaction and cannot block.
//
// This macro implements a bi-directional "avail/blocked" interface at each ring stop, but ring output cannot be blocked.
//
// Input interface:
//   /hop[*]
//      |in_pipe
//         @in_stage
//            $avail         // A transaction is available for consumption.
//            ?trans_valid = $avail && ! $blocked
//               /_trans
//                  $dest       // Destination hop
//                  $ANY        // Input transaction
//   /hop[*]
//      |out_pipe
//         @out_stage
//            //$blocked       // The corresponding output transaction, if valid, cannot be consumed, though
//                             //   backpressure is not supported at the output, so $blocked is assumed to be 1'b0,
//                             //   and this is not really an input. If connecting to another flow component,
//                             //   `BOGUS_USE($blocked) should be used with an assertion that $blocked is 1'b0.
// Output interface:
//   /hop[*]
//      |in_pipe
//         @in_stage
//            $blocked       // The corresponding input transaction, if valid, cannot be consumed.
//      |out_pipe
//         @out_stage
//            $avail         // A transaction is available for consumption.
//         @out_stage
//            ?$avail
//               /_trans
//                  $ANY        // Output transaction
// Arguments:
//   /_hop: The beh hier for a ring hop/stop.
//   [|/@][_in/_out]_[pipe/stage]:
//          The pipeline name and stage of the input and output according to the conventions of
//          the "avail/blocked" interface. Control logic is performed in the given stages, and
//          data MUXing can run behind this by the number of cycles given in >>data_delay.)
//   $_reset: As is standard for flow components.
//   |_name: Name of the ring pipeline.
//   /_trans: Name of transaction hierarchy.
// Other inputs:
//   M4 constants must be defined as created by a call to ['m4_define_hier(..)'] corresponding to /_hop,
//   and /_hop must have a low index of 0.
//
// Deprecated as an export. Internal use only. (Use simple_ring_v5.)
\TLV simple_ring_v4(/_hop, |_in_pipe, @_in_at, |_out_pipe, @_out_at, $_reset, |_name, /_trans, /_out_trans)
   m5_push_var(out_in_align, m5_align(@_out_at, @_in_at))
   m5_push_var(in_out_align, m5_align(@_in_at, @_out_at))
   m5_push_var(hop_name, m5_strip_prefix(/_hop))
   m5_push_trans(out_trans, $#, 9, /_out_trans, /_trans)
   m5_push_var(hop_hier_prefix, ['M4_']m5_uppercase(m5_hop_name))
   // Logic
   /_hop[*]
      m5+flow_interface(/_hop, [' |_in_pipe, @_in_at'], [' |_out_pipe, @_out_at'], $_reset)
      |default
         @0
            \SV_plus
               int prev_hop = (m5_hop_name + m4_echo(m5_hop_hier_prefix['_CNT']) - 1) % m4_echo(m5_hop_hier_prefix['_CNT']);
      |_in_pipe
         @_in_at
            $blocked = /_hop|_name<>0$passed_on;
      |_name
         @_in_at
            // Control calculation.
            $passed_on = /_hop[prev_hop]|_name>>1$pass_on;
            $valid = ! /_hop|_in_pipe<>0$reset_in &&
                     ($passed_on || /_hop|_in_pipe<>0$avail);
            $pass_on = $valid && ! /_hop|_out_pipe>>m5_out_in_align$trans_valid;
            ?$valid
               /_trans
                  $ANY =
                    |_name$passed_on
                        ? /_hop[prev_hop]|_name/_trans>>1$ANY
                        : /_hop|_in_pipe/_trans<>0$ANY;
      |_out_pipe
         // Ring out
         @_out_at
            $avail = /_hop|_name>>m5_in_out_align$valid && (/_hop|_name/_trans>>m5_in_out_align$dest == #m5_strip_prefix(/_hop));
            $trans_valid = $avail;  // No backpressure support: && ! $blocked;
            $reset = /_hop|_in_pipe>>m5_in_out_align$reset_in;
         ?$trans_valid
            @_out_at
               m5_out_trans
            m5_out_trans_ind   $ANY = /_hop|_name/_trans>>m5_in_out_align$ANY;
   m5_pop(out_in_align)
   m5_pop(in_out_align)
   m5_pop(hop_name)
   m5_pop_trans(out_trans)
   m5_pop(hop_hier_prefix)

// simple_ring_v4, with merged |pipe@stage scope args.
\TLV simple_ring_v5(/_hop, _in_scope, _out_scope, $_reset, |_name)
   m5+simple_ring_v4(
      /_hop, m5_split_stage(_in_scope), m5_split_stage(_out_scope), $_reset, |_name, m5_scope_trans(_in_scope), m5_scope_trans(_out_scope))


// A ring.
// Changes in _v2:
//   o $dest is moved under /ctrl
//   o $blocked at output is required (and therefore backpressure is permitted).
//
// Creates N ring stops, where a transaction can be injected into the ring (if not blocked) at any
// ring stop, destined for any other stop. The transaction is a simple TLV transaction. It traverses
// the ring from index 0 to N-1 continuing back to 0, one ring stop each #_hop_dist cycles, until it reaches
// its destination. Output from the ring comes from after the injection mux, so loopback is supported.
//
// Data muxing can be one cycle behind the control logic. (See >>_data_delay.)
//
// Input interface:
//   /hop[*]
//      |in_pipe
//         @in_stage
//            $avail         // A transaction is available for consumption.
//         ?trans_valid = $avail && ! $blocked
//            /_trans
//               @in_stage
//                  /ctrl  // Control signals that can have earlier timing than data. (See >>_data_delay.)
//                     $dest       // Destination hop
//                     $...        // As needed by $_can_expect_expr.
//               @(in_stage >>data_delay)
//                  $ANY        // Input transaction
//   /hop[*]
//      |out_pipe
//         @out_stage
//            $blocked       // The corresponding output transaction, if valid, cannot be consumed.
//                           // Backpressure is not supported at the output, so $blocked must be 1'b0.
// Output interface:
//   /hop[*]
//      |in_pipe
//         @in_stage
//            $blocked       // The corresponding input transaction, if valid, cannot be consumed.
//      |out_pipe
//         @out_stage
//            $avail         // A transaction is available for consumption.
//         @(out_stage >>data_delay)
//            ?trans_valid = $avail && ! $blocked
//               /_trans
//                  $ANY        // Output transaction
//                  // /ctrl$ANY is not provided at the output. (Once it is permitted to have empty $ANYs this could be added.)
// Arguments:
//   /_hop: The beh hier for a ring hop/stop.
//   [|/@][_in/_out]_[pipe/stage]:
//          The pipeline name and stage of the input and output according to the conventions of
//          the "avail/blocked" interface. Control logic is performed in the given stages, and
//          data MUXing can run behind this by the number of cycles given in >>data_delay.)
//   $_reset: As is standard for flow components.
//   |_name: Name of the ring pipeline.
//   /_trans: Name of transaction hierarchy.
//   >>_data_delay: [default: <>0] Stage offset of data relative to control, generally <>0 or >>1. Note that
//           values other than <>0 do not match the convention of flow macros. To hook up to a flow macro, the
//           control would be delayed by a cycle in both directions, and a one-cycle skid buffer would be needed
//           to absorb back-pressured data.
//   $_can_accept_expr: [default: destination matches] An expression in |_name@_in_at indicating, for valid flits, whether they can route out from the ring to the node (if not blocked).
//   #_hop_dist: [default: 1] The distance in cycles between hops.
// Other inputs:
//   M4 constants must be defined as created by a call to ['m4_define_hier(..)'] corresponding to /_hop,
//   and /_hop must have a low index of 0.
//
// Deprecated as an export. Internal use only. (Use ring_v2.)
\TLV ring(/_hop, |_in_pipe, @_in_at, |_out_pipe, @_out_at, $_reset, |_name, /_trans, >>_data_delay, $_can_accept_expr, #_hop_dist, /_out_trans)
   m5_push_var(data_delay, m4_defaulted_arg(>>_data_delay, <>0))
   m5_push_var(can_accept_expr, m4_defaulted_arg($_can_accept_expr, /_trans/ctrl<>0$dest == #m5_strip_prefix(/_hop)))
   m5_push_var(hop_dist, m4_defaulted_arg(#_hop_dist, 1))
   m5_push_var(out_in_align, m5_align(@_out_at, @_in_at))
   m5_push_var(in_out_align, m5_align(@_in_at, @_out_at))
   m5_push_var(hop_name, m5_strip_prefix(/_hop))
   m5_push_trans(out_trans, $#, 12, /_out_trans, /_trans)
   m5_push_var(hop_hier_prefix, ['M4_']m5_uppercase(m5_hop_name))
   // Logic
   /_hop[*]
      m5+flow_interface(/_hop, [' |_in_pipe, @_in_at'], [' |_out_pipe, @_out_at'], $_reset)
      |default
         @0
            \SV_plus
               int prev_hop = (m5_hop_name + m4_echo(m5_hop_hier_prefix['_CNT']) - 1) % m4_echo(m5_hop_hier_prefix['_CNT']);
      |_in_pipe
         @_in_at
            $blocked = /_hop|_name<>0$passed_on;
      |_name
         @_in_at
            // Control calculation.
            $passed_on = /_hop[prev_hop]|_name>>m5_hop_dist$pass_on;
            $valid = ! /_hop|_in_pipe<>0$reset_in &&
                     ($passed_on || /_hop|_in_pipe<>0$avail);
            $pass_on = $valid && ! /_hop|_out_pipe>>m5_out_in_align$trans_valid;
            ?$valid
               /_trans
                  /ctrl
                     $ANY =
                       |_name$passed_on
                          ? /_hop[prev_hop]|_name/_trans/ctrl>>m5_hop_dist$ANY
                          : /_hop|_in_pipe/_trans/ctrl<>0$ANY;
            $can_accept = $valid && (m5_can_accept_expr);
         @m5_stage_calc(@_in_at m5_data_delay)
            ?$valid
               /_trans
                  $ANY =
                    |_name$passed_on
                        ? /_hop[prev_hop]|_name/_trans>>m5_hop_dist$ANY
                        : /_hop|_in_pipe/_trans<>0$ANY;
      |_out_pipe
         // Ring out
         @_out_at
            $avail = /_hop|_name>>m5_in_out_align$can_accept;
            $trans_valid = $avail && ! $blocked;
            $reset = /_hop|_in_pipe>>m5_in_out_align$reset_in;
         ?$trans_valid
            @m5_stage_calc(@_out_at m5_data_delay)
               m5_out_trans
            m5_out_trans_ind   $ANY = /_hop|_name/_trans>>m5_in_out_align$ANY;
   m5_pop(data_delay)
   m5_pop(can_accept_expr)
   m5_pop(hop_dist)
   m5_pop(out_in_align)
   m5_pop(in_out_align)
   m5_pop(hop_name)
   m5_pop_trans(out_trans)
   m5_pop(hop_hier_prefix)

// ring, with merged |pipe@stage scope args.
\TLV ring_v2(/_hop, _in_scope, _out_scope, $_reset, |_name, >>_data_delay, $_can_accept_expr, #_hop_dist)
   m5+ring(
      /_hop, m5_split_stage(_in_scope), m5_split_stage(_out_scope), $_reset, |_name, m5_scope_trans(_in_scope), >>_data_delay, ['$_can_accept_expr'], #_hop_dist, m5_scope_trans(_out_scope))





//========================================
//
// Uncategorized
//


// A one-cycle speculation flow.
// m5+1cyc_speculate(m4_top, m4_in_pipe, m4_out_pipe, m4_spec_stage, m4_comp_stage, m4_pred_sigs)
// Eg:
//    m5+1cyc_speculate(top, in_pipe, out_pipe, 0, 1, ['$taken, $target'])
// Inputs:
//    |m4_in_pipe
//       @m4_pred_stage (or earlier)
//          /trans
//             $result1   // Correct result(s)
//             $result2
//          /pred_trans
//             $result1   // Predicted result(s)
// Outputs:
//    |m4_out_pipe
//       /trans
//          @m4_spec_stage
//             $result1
//             $result2
//          @m4_comp_stage
//             $valid
//
\TLV 1cyc_speculate(/_top,|_in_pipe,|_out_pipe,@_spec_stage,@_comp_stage,$_pred_sigs,/_trans)
   m5_push_var(trans_ind, m5_if_eq(/_trans, [''], [''], ['   ']))
   |_in_pipe
      ?$valid
         @_spec_stage
            /trans  // Context for non-speculative calculation.
            /pred_trans  // Context for prediction (speculative transaction).
               /_trans
            m5_trans_ind   $ANY = |_in_pipe/trans$ANY;  // Pass through real calculation by default.
         @_comp_stage
            /comp
               /_trans
            m5_trans_ind   // Pull speculative signals and actual ones for comparison to
            m5_trans_ind   // determine mispredict.
            m5_trans_ind   $ANY = |_in_pipe/trans$ANY ^ |_in_pipe/pred_trans$ANY;
               $mispred = | {$_pred_sigs};
      @_comp_stage
         // Unconditioned signal indicating need to delay 1 cycle.
         $delay = $valid && (
                       /comp$mispred ||  // misprediction
                       >>1$delay         // previous was delayed
                    );
   |_out_pipe
      /trans
         @_spec_stage
            // Context for transaction post-speculation, timed to correct speculation.
            $delayed = /_top|_in_pipe>>1$delay;
            // Use $maybe_valid as a condition if there isn't time to use $valid.
            $maybe_valid = /_top|_in_pipe<>0$valid || $delayed;
            ?$maybe_valid
               /_trans
            m5_trans_ind   $ANY = $delayed ? /_top|_in_pipe/trans>>1$ANY : /_top|_in_pipe/pred_trans<>0$ANY;
         @_comp_stage
            $valid = (/_top|_in_pipe<>0$valid && ! /_top|_in_pipe/comp<>0$mispred) || $delayed;
   m5_pop(trans_ind)



//=================
//
// For Credit Loop
//

// Credit counter.
// m4_credit_counter(CreditState, MAX_BIT, MAX_CREDIT, reset, incr_sig, decr_sig, ind)
// Eg: m5+credit_counter($Credit, 4, 10, /top|rs<>0$reset, $credit_returned, $credit_consumed)
\TLV credit_counter($_Credit, #_MAX_BIT, #_MAX_CREDIT, $_reset, $_incr, $_decr)
   $credit_upd = $_reset || ($_incr ^ $_decr);
   ?$credit_upd
      $_Credit[#_MAX_BIT:0] <=
           $_reset
              ? m5_calc(#_MAX_BIT + 1)'d['']#_MAX_CREDIT
              : ($_Credit + ($_incr ? m5_calc(#_MAX_BIT + 1)'d1 : '1));





//==========================================================
//
// SELF (Synchronous ELastic Flow) pipelines.
//

// One cycle of a SELF pipeline.
// m4_self_cycle(top, in_pipe, in_stage, mid_pipe, mid_stage, out_pipe, out_stage[, indentation_str])
//   top:                   eg: 'top'
//   in/mid/out_pipe/stage: The pipeline name and stage number of the input (A-phase) stage
//                          and the output stage.
//   indentation_str:       eg: '   ' to provide 1 additional level of indentation
//
// This creates backpressure and recirculation for a transaction going from in_pipe to out_pipe,
// where in_pipe/stage is one cycle from out pipe/stage without backpressure.  There are two
// stages of backpressure, one A-phase, and one B-phase.
//
// Currently, this uses recirculation, but it is intended to be modified to use latch enables
// to hold the transactions.
//
// Input interface:
//   |in_pipe
//      @in_stage
//         $avail         // A transaction is available for consumption.
//         ?trans_valid = $avail && ! $blocked
//            $ANY        // input transaction
//   |out_pipe
//      @out_stage
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output signals:
//   |in_pipe
//      @in_stage
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//   |out_pipe
//      @out_stage
//         $avail         // A transaction is available for consumption.
//         ?trans_valid   // $avail && ! $blocked
//            $ANY        // Output transaction

// Deprecated as an export. Internal use only. (Use self_cycle_v2.)
\TLV self_cycle(/_top, |_in_pipe, @_in_stage, |_mid_pipe, @_mid_stage, |_out_pipe, @_out_stage, /_trans, $_reset, /_mid_trans, /_out_trans)
   m5_push_trans(mid_trans, $#, 10, /_mid_trans, /_trans)
   m5_push_trans(out_trans, $#, 11, /_out_trans, /_trans)
   m5+bp_stage(/_top, |_in_pipe,  @_in_stage,           |_mid_pipe, @_mid_stage, /_trans, 1, 0, $_reset, , m5_mid_trans)  // Not sure indentation is passed right.
   m5+bp_stage(/_top, |_mid_pipe, @m5_stage_calc(@_mid_stage - 1), |_out_pipe, @_out_stage, m5_mid_trans, 0, 1, $_reset, , m5_out_trans)
   m5_pop_trans(mid_trans)
   m5_pop_trans(out_trans)

// self_cycle, with merged |pipe@stage scope args.
\TLV self_cycle_v2(/_top, _in_scope, _mid_scope, _out_scope, $_reset)
   m5+self_cycle(
      /_top, m5_split_stage(_in_scope), m5_split_stage(_mid_scope), m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_mid_scope), m5_scope_trans(_out_scope))



// A SELF pipeline.
// m4_self_pipeline(top, name, in_pipe, in_stage, first_phase, last_phase[, out_pipe, out_stage])
//
// m4_first_phase should be odd, m4_last_phase should be even.
// This creates recirculation from m4_first_phase to m4_last_phase.
//   (m4_last_phase - m4_first_phase + 1 recirculations).  Each phase from m4_first_phase
//   to m4_last_phase is a pipeline for transactions from a recirculation mux in @0/@0L (odd/even
//   phase) (soon to be clock gating with a @0/@0L enable), where transaction logic is intended
//   for @0L/@1 (odd/even).
//
// Transaction logic can be defined externally, and spread across the SELF pipeline.
// The transaction should come in on:
//   |m4_in_pipe@m4_in_stage (would align to: |m4_name[''](m4_first_phase-1)@1)
// and transaction logic placed in:
//   |m4_name['']m4_phase@0L(if even phase)/1(if odd phase)
// and the transaction leaves from:
//   |m4_name['']m4_last_phase@0 or |m4_out_pipe@(m4_out_stage-1)
//
// Input interface:
//   |m4_in_pipe
//      @m4_in_stage
//         $avail         // A transaction is available for consumption.
//         ?trans_valid = $avail && ! $blocked
//            $ANY        // input transaction.
//   |m4_name['']m4_last_phase  (or |m4_out_pipe@(m4_out_stage-1))
//      @1
//         $blocked       // The corresponding output transaction, if valid, cannot be consumed
//                        // and will recirculate.
// Output signals:
//   |m4_in_pipe
//      @m4_in_stage
//         $blocked       // The corresponding input transaction, if valid, cannot be consumed
//                        // and must recirculate.
//   |m4_name['']m4_last_phase  (or |m4_out_pipe@(m4_out_stage-1))
//      @1
//         $avail         // A transaction is available for consumption.
// Deprecated as an export. Internal use only. (Use self_pipeline_v2.)
\TLV self_pipeline(/_top, |_name, |_in_pipe, @_in_stage, #_first_phase, #_last_phase, |_out_pipe, @_out_stage, /_trans, $_reset, /_out_trans)
   m5_push_trans(out_trans, $#, 11, /_out_trans, /_trans)
   m4_forloop(['m4_cycle'], 0, m5_calc((#_last_phase - #_first_phase) / 2), ['
   m5_push_var(phase, m5_calc(#_first_phase + (m4_cycle * 2)))
   m5_push_var(in_p, m4_ifelse(m4_cycle, 0, |_in_pipe,  |_name['']m4_decr(m5_phase)))
   m5_push_var(in_s, m4_ifelse(m4_cycle, 0, @_in_stage, @1))
   m5_push_var(out_p, m4_ifelse(m4_ifelse(|_out_pipe, , NO_MATCH, )m4_cycle, m5_calc((#_last_phase - #_first_phase) / 2), |_out_pipe, |_name['']m4_incr(m5_phase)))
   m5_push_var(out_t, m4_ifelse(m4_ifelse(|_out_pipe, , NO_MATCH, )m4_cycle, m5_calc((#_last_phase - #_first_phase) / 2), m5_out_trans, /_trans))
   m5_push_var(out_s, m4_ifelse(m4_ifelse(@_out_stage, , NO_MATCH, )m4_cycle, m5_calc((#_last_phase - #_first_phase) / 2), @_out_stage, @1))
   m5+self_cycle(/_top, m5_in_p, m5_in_s, |_name['']m5_phase, @1, m5_out_p, m5_out_s, /_trans, $_reset, /_trans, m5_out_t)
   
   m5_pop(phase)
   m5_pop(in_p)
   m5_pop(in_s)
   m5_pop(out_p)
   m5_pop(out_s)
   m5_pop(out_t)'])
   m5_pop_trans(out_trans)
   

// self_pipeline, with merged |pipe@stage scope args.
\TLV self_pipeline_v2(/_top, |_name, _in_scope, #_first_phase, #_last_phase, _out_scope, $_reset)
   m5+self_pipeline(
      /_top, |_name, m5_split_stage(_in_scope), #_first_phase, #_last_phase, m5_split_stage(_out_scope), m5_scope_trans(_in_scope), $_reset, m5_scope_trans(_out_scope))



//==================
//
// For Testing
//

\TLV simple_flow_macro_testbench(/_name, _where)
   \viz_js
      box: {left: 0, top: 0, width: 100, height: 100, fill: "white"},
      where: {_where},
      init() {
         this.trans = {}  // Transaction Fabric.Objects indexed by $uid.asInt().
         return {}
      }
   |pipe1
      @0
         $reset = /top<>0$reset;
      @1
         \viz_js
            onTraceData() {
               let sigs = {$accepted: '$accepted', $uid: '/trans$uid'}
               let sigSet = this.sigSet(sigs)
               sigSet.sigs.step(-1)
               while(sigSet.forwardToValue(sigs.$accepted, 1)) {
                  let uid = sigs.$uid.asInt(null)
                  if (uid !== null) {
                     this.trans[uid] =
                        new fabric.Group({
                           box: new fabric.Rect({left: 0, top: 0, width: 100, height: 20, strokeWidth: 0, fill: "blue", originX: "center", originY: "center"}),
                           text: new fabric.Text(uid.toString(), {left: 0, top: 0, originX: "center", originY: "center"})
                        }, {visible: false})
                  }
               }
            }
         m4_rand($rand_avail, 0, 0)
         $avail = $rand_avail && ! $reset;
         $Cnt[7:0] <= $reset    ? '0 :
                      $accepted ? $Cnt + 8'b1 :
                                  $RETAIN;
         // Count the number of times backpressure is applied to an available transaction since the last.
         $BackpressureCnt[7:0] <= $reset || $accepted ? '0 :
                                  $avail && $blocked  ? $BackpressureCnt + 8'b1 :
                                                        $RETAIN;
         ?$accepted
            /trans
               $uid[7:0] = |pipe1$Cnt;
               // Flag whether this transaction was backpressured.
               $backpressured = |pipe1$BackpressureCnt > 8'b0;

   |pipe3
      @1
         //$reset = /top<>0$reset;
         $accepted = $avail && ! $blocked;
         $Cnt[7:0] <= $reset    ? '0 :
                      $accepted ? $Cnt + 8'b1 :
                                  $RETAIN;
         // Block output with 5/8 probability.
         m4_rand($blocked_rand, 2, 0)
         $blocked = $blocked_rand < 3'd5;
         ?$accepted
            /trans
               `BOGUS_USE($uid)
         $Error <= $reset    ? '0 :
                   $accepted ? $Error || (/trans$uid != $Cnt) :
                   $RETAIN;
         // Sticky indication that there was a backpressured transaction.
         $BackpressureApplied <= $reset    ? 1'b0 :
                                 $accepted ? $BackpressureApplied || /trans$backpressured :
                                             $RETAIN;
         
         $passed = $Cnt > 8 && ! $Error && $BackpressureApplied;


// A testbench for a router, where the router is a flow component with 0..n ports, that route transactions to
// destination ports, given by /_port/_trans$dest.
// Deprecated as an export. Internal use only. (Use router_testbench_v2.)
\TLV router_testbench(/_top, /_port, |_router_in, @_router_in, |_router_out, @_router_out, /_trans, $_reset, _where, /_router_out_trans)
   \viz_js
      box: {left: 0, top: 0, width: 100, height: 100, fill: "white"},
      where: {_where}
   // Without $_reset, we can have a cyclic reset loop through flow.
   m4_ifelse($_reset, [''], ['m4_errprint(['$_reset argument required for router_testbench macro'])'])
   /_port[*]
      // Define flow interface. Note that router ins are tb outs and outs are ins.
      m5+flow_interface(/_port, [' |_router_out, @_router_out'], [' |_router_in, @_router_in'], $_reset)
   m5_push_var(port, m5_strip_prefix(/_port))
   m5_push_trans(router_out_trans, $#, 10, /_router_out_trans, /_trans)
   m5_push_var(port_hier, m5_uppercase(m5_port))
   m5_push_var(PACKET_SIZE, 16)

   /tb
      |count
         @_router_in
            $CycCount[15:0] <= /_top/_port[0]|_router_in>>1$reset
                                  ? 16'b0 :
                                    $CycCount + 1;
            \SV_plus
               always_ff @(posedge clk) begin
                  \$display("Cycle: %0d", $CycCount);
               end
      /m4_hier_param(m5_port_hier, HIER)
         // STIMULUS
         |send
            @_router_in
               // Generate a transaction to inject sometimes (if needed)
               $reset = /_port|receive2>>m5_align(@_router_out, @_router_in)$reset;
               $valid_in = /tb|count<>0$CycCount == 3;
               ?$valid_in
                  /gen_trans
                     $cyc_cnt[15:0] = /tb|count<>0$CycCount;
                     $response_debug = 1'b0;  // Not a response (for debug)
                     $sender[m4_hier_param(m5_port_hier, INDEX_RANGE)] = #m5_port;
                     //m4_rand($size, M4_PACKET_SIZE-1, 0, #m4_port) // unused
                     m4_rand($dest_tmp, m4_hier_param(m5_port_hier, INDEX_MAX), 0, m5_port)
                     $dest[m4_hier_param(m5_port_hier, INDEX_RANGE)] = $dest_tmp % m4_hier_param(m5_port_hier, CNT);
                     //$dest[M4_['']M4_PORT['']_INDEX_RANGE] = #m4_port;
                     //$packet_valid = #m4_port == 0 ? 1'b1 : 1'b0; // valid for only first port - unused
               $avail = $valid_in || /_port|receive2>>m5_align(@_router_out, @_router_in)$valid_request;
               ?$avail
                  /trans_out
                     // Loopback requests as responses or use gen_trans.
                     $ANY = /_port|receive2>>m5_align(@_router_out, @_router_in)$valid_request
                                 ? /_port|receive2/_trans>>m5_align(@_router_out, @_router_in)$ANY :
                                   |send/gen_trans$ANY;
                     
                     \SV_plus
                        always_ff @(posedge clk) begin
                           if (! |send$reset && ! *reset && /_top/_port|_router_in<>0$accepted) begin
                              \$display("\|send[%0d]", #m5_port);
                              \$display("Sender: %0d, Orig. Cyc: %0d, Dest: %0d, Resp: %0d", $sender, $cyc_cnt, $dest, $response_debug);
                           end
                        end
         // Hook router out to |receive1 and determine transaction response routing (within the transaction).
         |receive1
            @_router_out
               $avail = /_top/_port|_router_out<>0$avail;
               $reset = /_top/_port|_router_out<>0$reset_in;
               ?$accepted
                  /_trans
                     $response_debug = 1'b1; // Turn this around as a response.
                     $request = $sender != #m5_port;  // Arrived as request?
                     $response = $sender == #m5_port; // Arrived as response?
                     $ANY = /_top/_port|_router_out['']m5_router_out_trans<>0$ANY;
                     // Reassign $dest to $sender to transition request to response (and if this isn't a request, we're done with $dest).
                     $dest[m4_hier_param(m5_port_hier, INDEX_RANGE)] = $sender;
         m5+bp_stage(/_port, |receive1, @_router_out, |receive2, @_router_out, /_trans)
         // A one-cycle backpressured stage to avoid 0-cycle loopback.
         |receive2
            @_router_out
               $valid_request = $accepted && /_trans$request;
               $valid_response = $accepted && /_trans$response;
               // Block requests that cannot loopback a response.
               $blocked = /_trans$request && /_top/_port|_router_in>>m5_align(@_router_in, @_router_out)$blocked;
               $accepted = $avail && ! $blocked;
               $generated_request =   /_top/_port|_router_in>>m5_align(@_router_in, @_router_out)$accepted &&
                                    ! /_top/_port|_router_in/_trans>>m5_align(@_router_in, @_router_out)$response_debug;
               $OutstandingPackets[m5_PACKET_SIZE-1:0] <=
                    $reset ? '0 :
                      ($OutstandingPackets +
                       ($generated_request ? m5_PACKET_SIZE'b1 : '0) -
                       ($valid_response ? m5_PACKET_SIZE'b1 : '0)
                      );
         |passed  // Aligned to |receive2, but given a new pipeline name to provide a cleaner interface for this $passed output.
            @_router_out
               $passed = ! /_port|receive2<>0$reset && /_port|receive2<>0$OutstandingPackets == '0 && /tb|count>>m5_align(@_router_in, @_router_out)$CycCount > 12;
   // Connect with DUT.
   /m4_hier_param(m5_port_hier, HIER)
      |_router_in
         @_router_in
            $avail = ! $reset && /_top/tb/_port|send<>0$avail;
            ?$avail
               /_trans
                  $ANY = /_top/tb/_port|send/trans_out<>0$ANY;
            $reset = /_top/tb/_port|receive2>>m5_align(@_router_out, @_router_in)$reset;
      |_router_out
         @_router_out
            $blocked = /_top/tb/_port|receive1<>0$blocked;
         m5_router_out_trans
   m5_pop(port)
   m5_pop_trans(router_out_trans)
   m5_pop(port_hier)
   m5_pop(PACKET_SIZE)

// router_testbench, with merged |pipe@stage scope args.
\TLV router_testbench_v2(/_top, /_port, _router_in_scope, _router_out_scope, $_reset, _where)
   m5+router_testbench(
      /_top, /_port, m5_split_stage(_router_in_scope), m5_split_stage(_router_out_scope), m5_scope_trans(_router_in_scope), $_reset, ['_where'], m5_scope_trans(_router_out_scope))


// This must be instantiated to use flow library visualization.
// TODO: Currently, there is no mechanism to localize this to allow for inclusion of
//       different versions of this library within the same design.
\TLV flow_lib_viz()
   // Provide access to helper functions as getScope("top").context.libs.flow.*.
   /flow_lib_viz
      \viz_js
         box: {strokeWidth: 0},
         init() {
            top = this.getScope("top").context
            if (! top.libs) {
               top.libs = {}
            }
            if (! top.libs.flow) {
               top.libs.flow = {}
            }
            top.libs.flow.hello = function() {
               console.log("Hello")
            }
         }

\SV
   /// This library was converted from M4 to M5. M4 treats "//" as a comment (protecting comment text from macro
   /// processing), while M5 does not, and this setting persists beyond the inclusion of a library file (including
   /// M5 itself). Restore the M4 setting so that includers see the same behavior as they did when including the M4
   /// version of this library. (The test design below also runs with this setting.)
   m4_changecom(['//'])
   m5_makerchip_module


\TLV
   $reset = *reset;
   
   \viz_js
      box: {left: 0, top: 0, width: 200, height: 200, fill: "lightgray"}
   /stall_stage_test
      m5+simple_flow_macro_testbench(
        /stall_stage_test,
        ['left: 5, top: 5, width: 90, height: 90']
        )
      m5+stall_stage_v2(/stall_stage_test, |pipe1@1/trans, |pipe3@1/trans)
   /stall_pipeline_test
      m5+simple_flow_macro_testbench(
         /stall_pipeline_test,
         ['left: 105, top: 5, width: 90, height: 90']
         )
      m5+stall_pipeline(/stall_pipeline_test, |pipe, 1, 3, /trans)
   /bp_pipeline_test
      m5+simple_flow_macro_testbench(
         /bp_pipeline_test,
         ['left: 5, top: 105, width: 90, height: 90']
         )
      m5+bp_pipeline(/bp_pipeline_test, |pipe, 1, 3, /trans)
   /ring_test
      m4_define_hier(M4_PORT, 4, 0)
      m5+router_testbench_v2(
         /ring_test, /port,
         |in@1/trans, |out@1/trans,
         /top<>0$reset,
         ['left: 105, top: 105, width: 90, height: 90']
         )
      m5+simple_ring_v5(/port, |in@1/trans, |out@1/trans, /top<>0$reset, |ring)
   
   
   *passed = *cyc_cnt > 100 &&
             (/top/stall_stage_test|pipe3>>1$passed &&
              /top/stall_pipeline_test|pipe3>>1$passed &&
              /top/bp_pipeline_test|pipe3>>1$passed &&
              | /top/ring_test/tb/port[*]|passed>>1$passed &&
              1'b1);
   *failed = *cyc_cnt > 102;
   
\SV
   endmodule
