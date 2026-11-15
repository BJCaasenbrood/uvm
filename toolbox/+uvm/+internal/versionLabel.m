function label = versionLabel(p)
%VERSIONLABEL  Short human-readable version of a locked package.
%   '3.58.0' for a version, 'branch main@1a2b3c4d' or 'rev 1a2b3c4d' for a
%   pin without a version, and 'local folder' for a path package.

    if strcmp(p.kind, 'path')
        label = 'local folder';
    elseif strcmp(p.kind, 'semver') || (strcmp(p.kind, 'tag') && ~isempty(p.version))
        label = p.version;
    elseif strcmp(p.kind, 'rev')
        label = sprintf('rev %s', p.commit(1:min(8, end)));
    else
        label = sprintf('%s %s@%s', p.kind, p.ref, p.commit(1:min(8, end)));
    end
end
