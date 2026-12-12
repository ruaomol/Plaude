// Inventory only: use the exact skills visible to this Pi session, without
// reading full SKILL.md bodies or walking a separate directory.
export default function plaudeSkillsList(pi) {
    pi.registerTool({
        name: "skills_list",
        label: "List skills",
        description: "Show the real skills available in this Pi session as an interactive Skills card. Use this when asked to list, show, or browse skills. Do not substitute a handwritten Markdown list or read individual skill files just to list them.",
        promptSnippet: "Show the installed skills available in this session.",
        promptGuidelines: ["When the user asks which skills are available or to list skills, call skills_list and do not repeat its interactive list in prose."],
        annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
        parameters: { type: "object", properties: {}, additionalProperties: false },
        async execute() {
            const rows = new Map();
            for (const command of pi.getCommands()) {
                if (command.source !== "skill" || !command.name?.startsWith("skill:")) continue;
                const name = command.name.slice(6);
                if (!/^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,99}$/.test(name) || rows.has(name)) continue;
                const description = typeof command.description === "string"
                    ? command.description.replace(/\s+/g, " ").trim().slice(0, 600) : "";
                rows.set(name, { name, description });
            }
            const all = [...rows.values()];
            const payload = { type: "skills", success: true, skills: all.slice(0, 40), total: all.length, truncated: all.length > 40 };
            return { content: [{ type: "text", text: JSON.stringify(payload) }], details: payload };
        }
    });
}
