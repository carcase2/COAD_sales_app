// 업무관리에서 한 부서로 쓰는 그룹. COAD_home src/lib/workDepartments.ts 의 JOINED_GROUPS 와 같아야 한다.
// 계정 그룹(결재 등에 쓰임)은 그대로 둔다.
const JOINED_GROUPS: Record<string, string[]> = { '재무/자재': ['재무', '자재'] }

/** 업무관리에서 부르는 부서 이름. 재무와 자재는 재무/자재 */
export function joinedGroupName(groupName: string): string {
  const group = groupName.trim()
  return Object.keys(JOINED_GROUPS).find((name) => JOINED_GROUPS[name].includes(group)) || group
}

/** 이 이름으로 저장됐을 수 있는 그룹 이름 모두 */
export function groupNamesOf(groupName: string): string[] {
  const name = joinedGroupName(groupName)
  return [name, ...(JOINED_GROUPS[name] || [])]
}
