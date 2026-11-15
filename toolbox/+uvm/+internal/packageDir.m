function folder = packageDir(pkg, root)
%PACKAGEDIR  Folder holding the files of a locked package.
%   For git packages this is a cache folder keyed by commit, so projects
%   using the same commit share one copy and an installed folder never
%   changes. For a local-folder ("path") package it is that folder itself,
%   resolved against the project ROOT when it is relative.

    if strcmp(pkg.kind, 'path')
        folder = pkg.source;
        isAbsolute = startsWith(folder, {'/', '\'}) || ~isempty(regexp(folder, '^[A-Za-z]:', 'once'));
        if ~isAbsolute
            folder = fullfile(root, folder);
        end
        folder = normalize(folder);
        return
    end
    folder = fullfile(uvm.internal.home(), 'pkgs', pkg.name, pkg.commit(1:min(12, end)));
end

function folder = normalize(folder)
%NORMALIZE  Resolve '.' and '..' segments without touching the file system.
    parts = strsplit(strrep(folder, '\', '/'), '/');
    kept = {};
    for i = 1:numel(parts)
        if strcmp(parts{i}, '.') || (isempty(parts{i}) && i > 1)
            continue
        elseif strcmp(parts{i}, '..') && numel(kept) > 1
            kept(end) = [];
        else
            kept{end + 1} = parts{i}; %#ok<AGROW>
        end
    end
    folder = strjoin(kept, filesep);
    if isempty(folder) || (numel(kept) == 1 && isempty(kept{1}))
        folder = filesep;
    end
end
