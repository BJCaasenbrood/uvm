function out = style(kind, text, command)
%STYLE  Bold text or clickable commands, where the Command Window shows them.
%   uvm.internal.style('bold', TEXT)
%   uvm.internal.style('link', TEXT, COMMAND)   clicking TEXT runs COMMAND
%   uvm.internal.style('command', COMMAND)      shows COMMAND, clicking runs it
%   In matlab -batch, terminals and logs TEXT comes back unchanged, so that
%   output stays plain.

    if strcmp(kind, 'command')
        command = text;
    end
    out = text;
    if ~hotlinks()
        return
    end
    if strcmp(kind, 'bold')
        out = ['<strong>' text '</strong>'];
    else
        out = sprintf('<a href="matlab:%s">%s</a>', strrep(command, '"', '&quot;'), text);
    end
end

function tf = hotlinks()
    try
        tf = logical(feature('hotlinks')) && ~batchStartupOptionUsed;
    catch
        tf = false;
    end
end
