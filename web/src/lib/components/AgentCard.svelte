<script lang="ts">
	import type { AgentTeammate } from '../types.js';
	import StatusDot from '@kleinbem/web-config/components/StatusDot';

	let {
		agent,
		onSelect
	}: {
		agent: AgentTeammate;
		onSelect?: (agent: AgentTeammate) => void;
	} = $props();

	let isMesh = $derived(agent.backend === 'mesh');
	let harnessLabel = $derived(agent.harness ?? 'goose');
</script>

<article
	class="group relative flex flex-col justify-between p-5 rounded-2xl border border-line bg-surface hover:bg-surface-high shadow-xs hover:shadow-md transition-all duration-150 hover:-translate-y-0.5"
>
	<div>
		<div class="flex items-start justify-between gap-3 mb-3">
			<div class="flex items-center gap-3">
				<div
					aria-hidden="true"
					class="h-10 w-10 rounded-xl bg-surface-high border border-line flex items-center justify-center text-xl select-none shrink-0 group-hover:scale-105 transition-transform"
				>
					{agent.avatar}
				</div>
				<div>
					<div class="flex items-center gap-2">
						<h3 class="font-bold text-sm text-heading">{agent.name}</h3>
						<span class="text-xs font-mono text-accent-soft-fg">{agent.handle}</span>
					</div>
					<p class="text-xs text-muted mt-0.5">{agent.role}</p>
				</div>
			</div>

			<div class="flex items-center gap-1.5 shrink-0">
				<StatusDot
					status={agent.status === 'busy' ? 'checking' : agent.status === 'offline' ? 'down' : 'healthy'}
					size="sm"
					pulse={agent.status === 'busy'}
				/>
				<span class="text-[10px] font-mono text-muted uppercase tracking-wider">{agent.status}</span>
			</div>
		</div>

		<p class="text-xs text-fg leading-relaxed mb-4">
			{agent.description}
		</p>
	</div>

	<div class="pt-3 border-t border-line flex flex-col gap-2.5 text-xs">
		<div class="flex items-center justify-between text-[11px] font-mono gap-2">
			<span class="text-muted shrink-0">Harness</span>
			<span class="px-1.5 py-0.5 rounded bg-status-warning-soft text-status-warning border border-status-warning-border">
				{harnessLabel}
			</span>
		</div>

		<div class="flex items-center justify-between text-[11px] font-mono gap-2">
			<span class="text-muted shrink-0">Model</span>
			<span class="px-1.5 py-0.5 rounded bg-surface-high text-fg border border-line truncate">
				{agent.model}
			</span>
		</div>

		<div class="flex items-center justify-between text-[11px] font-mono">
			<span class="text-muted">Engine</span>
			<span
				class="px-1.5 py-0.5 rounded {isMesh
					? 'bg-status-ai-soft text-status-ai border border-status-ai-border'
					: 'bg-status-success-soft text-status-success border border-status-success-border'}"
			>
				{isMesh ? 'MeshLLM cluster' : 'Ollama local'}
			</span>
		</div>

		<div class="flex flex-wrap gap-1 mt-1">
			{#each agent.tools as tool (tool)}
				<span class="px-1.5 py-0.5 text-[10px] font-mono rounded bg-surface-high text-muted border border-line">
					{tool}
				</span>
			{/each}
		</div>

		{#if onSelect}
			<button
				type="button"
				onclick={() => onSelect(agent)}
				class="mt-2 w-full py-1.5 px-3 rounded-xl bg-accent hover:bg-accent-hover text-accent-fg font-medium text-xs transition-colors cursor-pointer text-center"
			>
				Start Pairing Session
			</button>
		{/if}
	</div>
</article>
