function changes = lockChanges(before, after)
%LOCKCHANGES  What differs between two locks, package by package.
%   CHANGES is a struct array with fields name, from, to and change
%   ('updated', 'added', 'removed' or 'unchanged'). BEFORE may be [].

    changes = struct('name', {}, 'from', {}, 'to', {}, 'change', {});
    old = containers.Map();
    if ~isempty(before)
        for p = before.packages(:)'
            old(p.name) = p;
        end
    end
    seen = {};
    for p = after.packages(:)'
        seen{end + 1} = p.name; %#ok<AGROW>
        if ~old.isKey(p.name)
            changes(end + 1) = entry(p.name, '', uvm.internal.versionLabel(p), 'added'); %#ok<AGROW>
            continue
        end
        q = old(p.name);
        if strcmp(q.commit, p.commit) && strcmp(q.source, p.source)
            changes(end + 1) = entry(p.name, uvm.internal.versionLabel(q), uvm.internal.versionLabel(p), 'unchanged'); %#ok<AGROW>
        else
            changes(end + 1) = entry(p.name, uvm.internal.versionLabel(q), uvm.internal.versionLabel(p), 'updated'); %#ok<AGROW>
        end
    end
    for k = old.keys
        if ~any(strcmp(k{1}, seen))
            changes(end + 1) = entry(k{1}, uvm.internal.versionLabel(old(k{1})), '', 'removed'); %#ok<AGROW>
        end
    end
end

function e = entry(name, from, to, change)
    e = struct('name', name, 'from', from, 'to', to, 'change', change);
end
