///|
/// Host-published status for the typed MoonFind -> MoonTown boundary.
/// A browser may open `open_url` only when `state == "ready"` and the host
/// has verified both the durable handoff and the configured MoonTown service.
#derive(Debug, ToJson, FromJson)
pub(all) struct MoonTownHandoffStatusV1 {
  contract_id : String
  run_id : String
  state : String
  handoff_contract : String
  handoff_id : String?
  handoff_url : String?
  open_url : String?
  receipt_contract : String?
  receipt_status : String?
  detail : String
}

///|
/// Current durable MoonFind state projected by the trusted local host.
/// Endpoint fields are same-origin pack-host ports, never provider URLs.
#derive(Debug, ToJson, FromJson)
pub(all) struct UiWorkspaceSnapshotV1 {
  contract_id : String
  product_id : String
  generated_at : String
  book_workspace : String
  workspace : @app.ResearchWorkspaceProjection
  research_cowork_session_key : String?
  // A retained key is a nonsecret canonical MoonClaw runtime identifier.
  // Status is not-created, retained, creation-uncertain or reconnect-required;
  // retention does not assert that evidence was loaded or review was accepted.
  qa_cowork_session_key : String?
  qa_agent_status : String
  research_execution : @integration.ResearchExecutionRecordV1?
  capability_submit_url : String?
  capability_reconcile_url : String?
  capability_checkpoint_url : String?
  moonclaw_gateway_base : String?
  host_status : String
  host_blockers : Array[String]
  moontown_handoff : MoonTownHandoffStatusV1
  moontown_result : MoonTownResultViewV1?
  review_workflow : ReviewWorkflowStatusV1
}

///|
/// Read-only projection of the exact reducer artifact used by review.
/// A validated result is still pending named-human acceptance.
#derive(Debug, ToJson, FromJson)
pub(all) struct MoonTownResultViewV1 {
  contract_id : String
  run_id : String
  state : String
  detail : String
  source_ref : String?
  source_digest : String?
  output : @moontown.TownSynthesisOutput?
}

///|
/// Result of one local capability-host operation. `blocked` means no
/// external success is claimed; `execution` remains the latest durable
/// append-only MoonFind checkpoint.
#derive(Debug, ToJson, FromJson)
pub(all) struct CapabilityOperationReplyV1 {
  contract_id : String
  operation : String
  blocked : Bool
  message : String
  execution : @integration.ResearchExecutionRecordV1
}

///|
/// Browser request for a trusted-host checkpoint. The host re-reads the
/// session from MoonClaw and never trusts browser-supplied run status.
#derive(Debug, ToJson, FromJson)
pub(all) struct MoonClawSessionCheckpointRequestV1 {
  contract_id : String
  session_key : String
}

///|
/// Idempotent acknowledgement for a strictly correlated MoonTown result.
/// A successful ingest still means `review_status == "pending"`; it is never
/// a MoonBook review decision.
#derive(Debug, ToJson, FromJson)
pub(all) struct MoonTownResultIngestReplyV1 {
  contract_id : String
  state : String
  run_id : String
  handoff_id : String
  receipt_status : String
  review_status : String
  idea_count : Int32
  receipt_ref : String
  output_ref : String
  envelope_ref : String
  message : String
}

///|
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewGapInputV1 {
  present : Bool
  severity : Int32
  summary : String
}

///|
/// Named-human input captured by MoonFind. The trusted host adds the durable
/// run identity and timestamp before producing a MoonChat bundle.
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewPrepareRequestV1 {
  contract_id : String
  source_digest : String?
  reviewer_name : String
  outcome : String
  accepted_idea_ids : Array[String]
  rejected_idea_ids : Array[String]
  rationale : String
  information_gap : ReviewGapInputV1
  recognition_gap : ReviewGapInputV1
  decisiveness_gap : ReviewGapInputV1
}

///|
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewPrepareReplyV1 {
  contract_id : String
  state : String
  run_id : String
  review_id : String
  source_ref : String
  source_digest : String
  bundle_ref : String
  operation_ref : String
  message : String
}

///|
/// The browser returns the exact verified MoonFlow intake to the trusted
/// pack host. The host revalidates every binding and produces the immutable
/// generic receiver receipt; the browser never invents authority or digests.
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewMoonFlowReceiptRequestV1 {
  contract_id : String
  intake : Json
}

///|
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewMoonFlowReceiptReplyV1 {
  contract_id : String
  run_id : String
  handoff_token : String
  receipt_path : String
  receiver_receipt : Json
  message : String
}

///|
/// A MoonFlow-correlated MoonChat result is transported as exact text so the
/// host can verify the adapter's byte digest before parsing it.
#derive(Debug, ToJson, FromJson)
pub(all) struct MoonChatResultIngestRequestV1 {
  contract_id : String
  product_id : String
  status : String
  output_digest : String
  output_artifact_ref : String
  record_text : String
}

///|
#derive(Debug, ToJson, FromJson)
pub(all) struct MoonChatResultIngestReplyV1 {
  contract_id : String
  state : String
  run_id : String
  review_id : String
  record_ref : String
  record_digest : String
  submission_ref : String?
  next_operation_ref : String?
  message : String
}

///|
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewWorkflowStatusV1 {
  contract_id : String
  run_id : String
  state : String
  prepare_url : String?
  moonchat_ingest_url : String?
  moonchat_operation_ref : String?
  bundle_ref : String?
  record_ref : String?
  bookkeeper_operation_ref : String?
  bookkeeper_submission_ref : String?
  detail : String
  decision_receipt : ReviewDecisionReceiptViewV1?
}

///|
/// Read-only retained human decision. A linked MoonChat receipt is not a
/// MoonBook receiver acknowledgement or acceptance.
#derive(Debug, ToJson, FromJson)
pub(all) struct ReviewDecisionReceiptViewV1 {
  review_id : String
  reviewer_id : String
  reviewer_name : String
  outcome : String
  rationale : String
  accepted_idea_ids : Array[String]
  rejected_idea_ids : Array[String]
  objections : Array[String]
  source_ref : String
  source_digest : String
  source_revision_id : String
  source_current : Bool
  review_status : String
  delivery_status : String
  evidence_status : String
  record_ref : String?
  record_digest : String?
  bookkeeper_state : String
  detail : String
}

///|
#derive(Debug, ToJson, FromJson)
struct CoworkCheckpointRun {
  id : String
  status : String
  summary : String?
  error : String?
  workspace_dir : String?
}

///|
#derive(Debug, FromJson)
struct CoworkCheckpointDetail {
  linked_run : CoworkCheckpointRun?
}

///|
#derive(Debug, FromJson)
struct CoworkCheckpointPayload {
  session : CoworkCheckpointDetail
}
