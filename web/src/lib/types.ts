export const APP_VERSION = '0.1.0';

export type TabId = 'session' | 'teammates' | 'compute';

export type ConnectionMode = 'checking' | 'live' | 'standby' | 'preview';

export type AgentStatus = 'idle' | 'busy' | 'offline';

export type AcpHarness = 'goose' | 'buzz-agent' | 'pi-acp' | 'amp-acp' | 'codex-acp' | 'claude-agent-acp';

export interface AgentTeammate {
	id: string;
	handle: string;
	name: string;
	role: string;
	description: string;
	avatar: string;
	harness?: AcpHarness;
	backend: 'ollama' | 'mesh';
	model: string;
	systemPrompt?: string;
	tools: string[];
	status: AgentStatus;
}

export interface ToolCall {
	tool: string;
	input?: string;
	output?: string;
	status?: 'running' | 'completed' | 'failed';
}

export interface ChatMessage {
	id: string;
	role: 'user' | 'assistant' | 'thought';
	author?: string;
	content: string;
	isError?: boolean;
	isPreview?: boolean;
	toolCalls?: ToolCall[];
	timestamp: string;
}

export interface ComputeNode {
	id: string;
	host: string;
	nodeType: 'laptop' | 'gpu-box' | 'cluster-peer';
	backend: 'ollama' | 'mesh';
	activeModel: string;
	models?: string[];
	vramUsedGb: number;
	vramTotalGb: number;
	tokensPerSec: number;
	latencyMs: number;
	status: 'healthy' | 'degraded' | 'down' | 'checking' | 'unknown';
}

export interface HarnessReadiness {
	id: AcpHarness;
	available: boolean;
}

export interface ExtensionReadiness {
	id: string;
	name: string;
	type: string;
	enabled: boolean;
}

export interface BackendStatusResponse {
	activeBackend: 'mesh' | 'ollama' | 'standby';
	configuredBackend: 'auto' | 'mesh' | 'ollama';
	defaultModel: string;
	chatEnabled: boolean;
	host: string;
	nodes: ComputeNode[];
	agents?: AgentTeammate[];
	harnesses?: HarnessReadiness[];
	extensions?: ExtensionReadiness[];
}
